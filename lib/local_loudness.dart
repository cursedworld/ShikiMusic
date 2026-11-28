import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'atomic_file_store.dart';
import 'local_music_catalog.dart';
import 'mp3_loudness_worker.dart';
import 'mp3_metadata.dart';

const localLoudnessFileName = 'local_loudness.json';
const _maxScanBytes = 256 * 1024 * 1024;
const _maxEntries = 10000;
const _maxStoreBytes = 2 * 1024 * 1024;

typedef LoudnessProgress = ({
  int completed,
  int total,
  double current,
  bool saving,
});

enum LoudnessStatus { complete, cancelled, saveFailed }

typedef LoudnessBatch = ({
  LoudnessStatus status,
  int measured,
  int tagged,
  int cached,
  int failed,
});
typedef _Stamp = ({int size, int modified, int changed});
typedef _Entry = ({_Stamp stamp, double gain});

/// Device-only measurements for MP3s copied into our library. Playback only
/// opens the tag and, on a cache hit, checks the file stamp; it never decodes.
class LocalLoudnessStore {
  LocalLoudnessStore(this._directory, {LoudnessMeasurement? measure})
    : _measure = measure ?? measureMp3Loudness,
      _file = File('${_directory.path}/$localLoudnessFileName');

  final Directory _directory;
  final File _file;
  final LoudnessMeasurement _measure;
  Future<Map<String, _Entry>>? _entries;
  bool _scanning = false;

  Future<double> gainForSource(String path) async {
    final tag = await readMp3TrackGainTag(path);
    if (tag != null) return tag;
    final file = File(path);
    final name = file.uri.pathSegments.last;
    final digest = localAssetDigest(name);
    if (digest == null || name != localAudioName(digest)) return 1;
    final owned = resolveLocalMusicAsset(_directory, name);
    if (!_samePath(file, owned)) return 1;
    final saved = (await _load())[digest];
    return saved != null && await _stamp(owned) == saved.stamp ? saved.gain : 1;
  }

  Future<LoudnessBatch> scan(
    Iterable<String> digests, {
    required LoudnessCancellation cancellation,
    void Function(LoudnessProgress)? onProgress,
  }) async {
    if (_scanning) throw StateError('A loudness scan is already running');
    _scanning = true;
    try {
      final targets = digests.where(isLocalDigest).toSet();
      final previous = await _load();
      final pending = <String, _Entry>{};
      var completed = 0, tagged = 0, cached = 0, failed = 0;
      void report([double current = 0, bool saving = false]) =>
          onProgress?.call((
            completed: completed,
            total: targets.length,
            current: current,
            saving: saving,
          ));
      LoudnessBatch result(LoudnessStatus status) => (
        status: status,
        measured: status == LoudnessStatus.complete ? pending.length : 0,
        tagged: tagged,
        cached: cached,
        failed: failed,
      );

      for (final digest in targets) {
        if (cancellation.cancelled) break;
        report();
        final file = resolveLocalMusicAsset(_directory, localAudioName(digest));
        final before = await _stamp(file);
        if (before == null) {
          failed++;
        } else if (await readMp3TrackGainTag(file.path) != null) {
          tagged++;
        } else if (previous[digest]?.stamp == before) {
          cached++;
        } else if (before.size > _maxScanBytes) {
          failed++;
        } else if (!cancellation.cancelled) {
          final lufs = await _measure(file.absolute.path, cancellation, report);
          if (cancellation.cancelled) break;
          if (lufs == null || !lufs.isFinite || await _stamp(file) != before) {
            failed++;
          } else {
            final db = (-18 - lufs).clamp(-60.0, 0.0);
            pending[digest] = (
              stamp: before,
              gain: math.pow(10, db / 20).toDouble(),
            );
          }
        }
        completed++;
      }
      if (cancellation.cancelled) return result(LoudnessStatus.cancelled);

      if (pending.isNotEmpty) {
        report(0, true);
        if (cancellation.cancelled) return result(LoudnessStatus.cancelled);
        final next = Map<String, _Entry>.of(previous);
        for (final row in pending.entries) {
          next.remove(row.key);
          next[row.key] = row.value;
        }
        while (next.length > _maxEntries) {
          next.remove(next.keys.first);
        }
        try {
          await atomicFileStore.writeString(
            _file,
            jsonEncode({
              'version': 1,
              'tracks': next.map(
                (digest, row) => MapEntry(digest, [
                  row.stamp.size,
                  row.stamp.modified,
                  row.stamp.changed,
                  row.gain,
                ]),
              ),
            }),
          );
          _entries = Future.value(next);
        } on FileSystemException {
          return result(LoudnessStatus.saveFailed);
        }
      }
      return result(LoudnessStatus.complete);
    } finally {
      _scanning = false;
    }
  }

  Future<Map<String, _Entry>> _load() => _entries ??= _read();

  Future<Map<String, _Entry>> _read() async {
    try {
      if (await FileSystemEntity.type(_file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await _file.length() > _maxStoreBytes) {
        return {};
      }
      final data = jsonDecode(await _file.readAsString());
      if (data is! Map || data['version'] != 1 || data['tracks'] is! Map) {
        return {};
      }
      final rows = data['tracks'] as Map;
      final entries = <String, _Entry>{};
      for (final row in rows.entries.take(_maxEntries)) {
        final digest = row.key;
        if (!isLocalDigest(digest)) continue;
        if (row.value case [
          final int size,
          final int modified,
          final int changed,
          final num gain,
        ] when size > 0 && size <= _maxScanBytes && gain > 0 && gain <= 1) {
          entries[digest as String] = (
            stamp: (size: size, modified: modified, changed: changed),
            gain: gain.toDouble(),
          );
        }
      }
      return entries;
    } on FormatException {
      return {};
    } on FileSystemException {
      return {};
    }
  }
}

Future<_Stamp?> _stamp(File file) async {
  try {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) return null;
    return (
      size: stat.size,
      modified: stat.modified.microsecondsSinceEpoch,
      changed: stat.changed.microsecondsSinceEpoch,
    );
  } on FileSystemException {
    return null;
  }
}

bool _samePath(File a, File b) {
  String normalized(File file) {
    final path = file.absolute.uri.normalizePath().toFilePath();
    return Platform.isWindows ? path.toLowerCase() : path;
  }

  return normalized(a) == normalized(b);
}

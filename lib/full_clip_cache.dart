import 'dart:convert';
import 'dart:io';

import 'atomic_file_store.dart';

final _serverClip = RegExp(r'^(video_([1-9][0-9]*))(?:_[a-f0-9]{64})?\.mp4$');
final _localClip = RegExp(r'^(local_video_[a-f0-9]{64})\.mp4$');

/// The file layout's stable slot; versioned copies share the same key.
class ManagedFullClip {
  const ManagedFullClip._(this.key, this.trackId);

  final String key;
  final int? trackId;

  static ManagedFullClip? parse(String name) {
    if (name.length > 100) return null;
    final server = _serverClip.firstMatch(name);
    if (server != null && server.end == name.length) {
      final id = int.tryParse(server[2]!);
      return id == null ? null : ManagedFullClip._(server[1]!, id);
    }
    final local = _localClip.firstMatch(name);
    return local == null || local.end != name.length
        ? null
        : ManagedFullClip._(local[1]!, null);
  }
}

class FullClipCleanupResult {
  const FullClipCleanupResult({
    this.removedBytes = 0,
    this.removedFiles = 0,
    this.skippedFiles = 0,
    this.failed = false,
  });

  final int removedBytes, removedFiles, skippedFiles;
  final bool failed;
}

/// Records explicit evictions before touching video files. The playback
/// fallback and the update index can then honor them even after a restart.
class FullClipCache {
  FullClipCache(this.directory, {void Function(File)? deleteFile})
    : _deleteFile = deleteFile ?? _unlink;

  static const _ledgerName = 'full_clip_evictions.json';
  static const _maxLedgerBytes = 1024 * 1024;
  final Directory directory;
  final void Function(File) _deleteFile;
  final _removing = <String>{};
  Set<String> _suppressed = const {};
  Future<void>? _loading;
  bool _clearing = false;

  bool isSuppressed(String? key) => _suppressed.contains(key);
  bool isRemoving(String? key) => _removing.contains(key);
  Future<void> load() => _loading ??= _read();

  static void _unlink(File file) => file.deleteSync();
  static File _ledger(Directory root) => File('${root.path}/$_ledgerName');

  static Future<bool> _ledgerExists(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw const FormatException('Invalid full-clip eviction file');
    }
    return true;
  }

  Future<void> _read() async {
    final file = _ledger(directory);
    if (!await _ledgerExists(file)) return;
    final reader = await file.open();
    final List<int> bytes;
    try {
      final size = await reader.length();
      if (size > _maxLedgerBytes) {
        throw const FormatException('Full-clip eviction file too large');
      }
      bytes = await reader.read(size + 1);
    } finally {
      await reader.close();
    }
    if (bytes.length > _maxLedgerBytes) {
      throw const FormatException('Full-clip eviction file too large');
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! List ||
        !data.every(
          (key) =>
              key is String && ManagedFullClip.parse('$key.mp4')?.key == key,
        )) {
      throw const FormatException('Invalid full-clip eviction entries');
    }
    _suppressed = data.cast<String>().toSet();
  }

  Future<void> _remember(Directory root) async {
    if (_removing.every(_suppressed.contains)) return;
    final next = {..._suppressed, ..._removing};
    final bytes = utf8.encode(jsonEncode(next.toList()..sort()));
    if (bytes.length > _maxLedgerBytes) {
      throw const FormatException('Full-clip eviction file too large');
    }
    final file = _ledger(root);
    await _ledgerExists(file);
    await atomicFileStore.writeBytes(file, bytes);
    _suppressed = next;
  }

  /// [ownedKeys] comes from the local catalog or the validated download index.
  /// Profile names alone never authorize removal.
  Future<FullClipCleanupResult> clear({
    required Set<String> ownedKeys,
    required bool Function(ManagedFullClip clip) isBusy,
  }) async {
    if (_clearing) return const FullClipCleanupResult(failed: true);
    _clearing = true;
    var bytes = 0, removed = 0, skipped = 0;
    var failed = false;
    try {
      await load();
      final root = Directory(await directory.resolveSymbolicLinks());
      final candidates = <({File file, ManagedFullClip clip})>[];
      await for (final file in root.list(followLinks: false)) {
        if (file is! File) continue;
        final clip = ManagedFullClip.parse(file.uri.pathSegments.last);
        if (clip == null || !ownedKeys.contains(clip.key)) continue;
        if (isBusy(clip)) {
          skipped++;
          continue;
        }
        _removing.add(clip.key);
        candidates.add((file: file, clip: clip));
      }
      await _remember(root);
      for (final (:file, :clip) in candidates) {
        try {
          final resolved = await file.resolveSymbolicLinks();
          final samePath = Platform.isWindows
              ? resolved.toLowerCase() == file.path.toLowerCase()
              : resolved == file.path;
          if (!samePath ||
              FileSystemEntity.typeSync(file.path, followLinks: false) !=
                  FileSystemEntityType.file) {
            failed = true;
            continue;
          }
          final stat = file.statSync();
          if (stat.type != FileSystemEntityType.file) {
            failed = true;
            continue;
          }
          if (isBusy(clip)) {
            skipped++;
            continue;
          }
          // No Dart work can reserve the file between this check and unlink.
          // Non-recursive unlink does not follow a substituted file link.
          _deleteFile(file);
          bytes += stat.size;
          removed++;
        } on FileSystemException {
          failed = true;
        }
      }
    } on FileSystemException {
      failed = true;
    } on FormatException {
      failed = true;
    } finally {
      _removing.clear();
      _clearing = false;
    }
    return FullClipCleanupResult(
      removedBytes: bytes,
      removedFiles: removed,
      skippedFiles: skipped,
      failed: failed,
    );
  }
}

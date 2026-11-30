import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'atomic_file_store.dart';
import 'lrc_parser.dart' show validLyricLineText;
import 'lyric_text_edits.dart';
import 'lyric_timing.dart';
import 'lyric_timing_proposals.dart';
import 'server_config.dart';

typedef DeliverEditProposal =
    Future<LyricTimingProposalResult> Function(
      int trackId,
      String endpoint,
      Map<String, Object> body,
      Future<void> abort,
    );

enum _Kind {
  timing('lyric-timing-proposals'),
  text('lyric-text-proposals'),
  details('track-details-proposals');

  const _Kind(this.endpoint);
  final String endpoint;

  List<String> get revisionFields => this == details
      ? const ['base_version']
      : const ['audio_sha256', 'lrc_sha256'];

  bool validField(String name, Object value) => switch (this) {
    timing =>
      name == 'advance_ms' &&
          value is int &&
          value != 0 &&
          value.abs() <= 10000,
    text => _lineIndex(name) && value is String && validLyricLineText(value),
    details =>
      const {'title', 'artist', 'album'}.contains(name) &&
          value is String &&
          value.isNotEmpty &&
          value.trim() == value &&
          value.runes.length <= (name == 'artist' ? 512 : 100) &&
          !value.runes.any(
            (r) =>
                r < 32 ||
                (127 <= r && r <= 159) ||
                (0xd800 <= r && r <= 0xdfff),
          ),
  };
}

bool _lineIndex(String key) {
  final index = int.tryParse(key);
  return index != null && index >= 0 && index.toString() == key;
}

final _fingerprint = RegExp(r'^[a-f0-9]{64}$');
const _maxEntries = 64;
const _maxBytes = 4 * 1024 * 1024;

class _QueuedEdit {
  const _QueuedEdit(this.kind, this.id, this.version, this.changes);

  final _Kind kind;
  final int id;
  final Map<String, String> version;
  final Map<String, Object> changes;
  (_Kind, int) get slot => (kind, id);

  static bool validVersion(_Kind kind, Map<String, String>? version) =>
      version != null &&
      version.length == kind.revisionFields.length &&
      kind.revisionFields.every(
        (key) => _fingerprint.hasMatch(version[key] ?? ''),
      );

  static _QueuedEdit? decode(Object? json) {
    if (json is! Map ||
        json['id'] is! int ||
        (json['id'] as int) <= 0 ||
        json['version'] is! Map ||
        json['changes'] is! Map) {
      return null;
    }
    final kind = _Kind.values.where((k) => k.name == json['kind']).firstOrNull;
    if (kind == null) return null;
    final version = Map<String, String>.from(json['version'] as Map);
    final changes = Map<String, Object>.from(json['changes'] as Map);
    if (!validVersion(kind, version) ||
        changes.isEmpty ||
        changes.length > (kind == _Kind.text ? 128 : 3) ||
        !changes.entries.every((e) => kind.validField(e.key, e.value))) {
      return null;
    }
    return _QueuedEdit(kind, json['id'] as int, version, changes);
  }

  Map<String, Object> toJson() => {
    'kind': kind.name,
    'id': id,
    'version': version,
    'changes': changes,
  };

  Map<String, Object> get body {
    final fields = changes.keys.toList()..sort();
    return switch (kind) {
      _Kind.timing => {...version, ...changes},
      _Kind.text => {
        ...version,
        'edits': [
          for (final field in fields)
            {'line_index': int.parse(field), 'text': changes[field]!},
        ],
      },
      _Kind.details => {
        ...version,
        'request_id': sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  id,
                  version['base_version'],
                  for (final field in fields) [field, changes[field]],
                ]),
              ),
            )
            .toString(),
        'changes': changes,
      },
    };
  }
}

/// Durable, per-server delivery. It never reads or alters the local edits
/// themselves; callers record only the fields they just saved with consent.
class EditProposalOutbox extends ChangeNotifier {
  EditProposalOutbox(
    Directory directory, {
    required String serverBase,
    required bool Function() canSend,
    required DeliverEditProposal deliver,
  }) : _file = File(
         '${directory.path}${Platform.pathSeparator}edit_outbox_'
         '${sha256.convert(utf8.encode(normalizeServerBaseUrl(serverBase)))}.json',
       ),
       _canSend = canSend,
       _deliver = deliver;

  final File _file;
  final bool Function() _canSend;
  final DeliverEditProposal _deliver;
  Map<(_Kind, int), _QueuedEdit> _pending = {};
  final _retryAt = <_Kind, DateTime>{};
  Future<void> _tail = Future.value();
  Future<void>? _draining;
  Completer<void>? _abort;
  bool _disposed = false;
  bool _enabled = false;
  bool _revoking = false;
  int _recording = 0;

  bool get enabled => _enabled && !_revoking;
  int get pendingCount => _pending.length;
  LyricTimingProposalResult? lastProblem;

  Future<void> load() async {
    if (!await _file.exists() || await _file.length() > _maxBytes) return;
    final json = jsonDecode(await _file.readAsString());
    if (json is! Map || json['schema'] != 1 || json['enabled'] != true) return;
    final entries = json['entries'];
    if (entries is! List || entries.length > _maxEntries) return;
    final restored = <(_Kind, int), _QueuedEdit>{};
    for (final item in entries) {
      final edit = _QueuedEdit.decode(item);
      if (edit != null) restored[edit.slot] = edit;
    }
    if (_disposed) return;
    _enabled = true;
    _pending = restored;
    notifyListeners();
  }

  Future<T> _serial<T>(Future<T> Function() work) {
    final next = _tail.then((_) => work());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _persist(
    bool enabled,
    Map<(_Kind, int), _QueuedEdit> pending,
  ) async {
    final data = jsonEncode({
      'schema': 1,
      'enabled': enabled,
      'entries': pending.values.map((edit) => edit.toJson()).toList(),
    });
    if (pending.length > _maxEntries || utf8.encode(data).length > _maxBytes) {
      throw StateError('Edit proposal outbox is full.');
    }
    await atomicFileStore.writeString(_file, data);
    _pending = pending;
    _enabled = enabled;
    if (!_disposed) notifyListeners();
  }

  Future<void> setEnabled(bool enabled) {
    if (!enabled) {
      _revoking = true;
      pauseTransmission();
    }
    return _serial(() async {
      if (_disposed) return;
      await _persist(enabled, enabled ? _pending : {});
      _revoking = false;
      _retryAt.clear();
      lastProblem = null;
      if (!_disposed) notifyListeners();
    });
  }

  Future<bool> recordDetails(
    int id,
    String? revision,
    Map<String, String?>? changed, {
    required bool share,
  }) => _record(
    _Kind.details,
    id,
    revision == null ? null : {'base_version': revision},
    changed,
    share: share,
  );

  Future<bool> recordTiming(
    int id,
    LyricTimingCorrection? edit, {
    required bool share,
  }) => _record(
    _Kind.timing,
    id,
    edit == null
        ? null
        : {'audio_sha256': edit.audioSha256, 'lrc_sha256': edit.lrcSha256},
    edit == null ? null : {'advance_ms': edit.advanceMilliseconds},
    share: share,
  );

  Future<bool> recordText(
    int id,
    LyricTextCorrection? edit,
    int line, {
    required bool share,
  }) => _record(
    _Kind.text,
    id,
    edit == null
        ? null
        : {'audio_sha256': edit.audioSha256, 'lrc_sha256': edit.lrcSha256},
    {line.toString(): edit?.edits[line]},
    share: share,
  );

  Future<bool> _record(
    _Kind kind,
    int id,
    Map<String, String>? version,
    Map<String, Object?>? fields, {
    required bool share,
  }) async {
    if (id <= 0 || _disposed) return false;
    _recording++;
    var added = false;
    try {
      added = await _serial(() async {
        if (!enabled || _disposed) return false;
        final slot = (kind, id);
        final old = _pending[slot];
        final changes = <String, Object>{
          if (fields != null &&
              old != null &&
              (version == null || mapEquals(old.version, version)))
            ...old.changes,
        };
        final canAdd = share && _QueuedEdit.validVersion(kind, version);
        var queued = false;
        for (final entry
            in fields?.entries ?? const <MapEntry<String, Object?>>[]) {
          final value = entry.value;
          if (canAdd && value != null && kind.validField(entry.key, value)) {
            changes[entry.key] = value;
            queued = true;
          } else {
            changes.remove(entry.key);
          }
        }
        final next = Map.of(_pending);
        if (changes.isEmpty) {
          if (next.remove(slot) == null) return false;
        } else {
          if (changes.length > 128) {
            throw StateError('Too many queued lyric lines.');
          }
          next[slot] = _QueuedEdit(
            kind,
            id,
            canAdd ? version! : old!.version,
            changes,
          );
        }
        await _persist(true, next);
        return queued;
      });
      return added;
    } finally {
      _recording--;
      if (added && _canTransmit) unawaited(flush());
    }
  }

  bool get _canTransmit =>
      !_disposed && enabled && _canSend() && _recording == 0;

  Future<void> flush() {
    if (!_canTransmit || _pending.isEmpty) return Future.value();
    return _draining ??= _drain().whenComplete(() => _draining = null);
  }

  Future<void> _drain() async {
    while (_canTransmit) {
      final now = DateTime.now();
      final item = _pending.values.where((edit) {
        final waiting = _retryAt[edit.kind];
        return waiting == null || !waiting.isAfter(now);
      }).firstOrNull;
      if (item == null) return;
      final abort = _abort = Completer<void>();
      try {
        final result = await _deliver(
          item.id,
          item.kind.endpoint,
          item.body,
          abort.future,
        );
        if (abort.isCompleted || _disposed || !enabled || !_canSend()) return;
        if (result == LyricTimingProposalResult.unavailable ||
            result == LyricTimingProposalResult.rateLimited) {
          _retryAt[item.kind] = DateTime.now().add(
            Duration(
              seconds: result == LyricTimingProposalResult.rateLimited
                  ? 60
                  : 10,
            ),
          );
          continue;
        }
        await _serial(() async {
          if (!enabled || _disposed || !identical(_pending[item.slot], item)) {
            return;
          }
          if (result == LyricTimingProposalResult.versionConflict ||
              result == LyricTimingProposalResult.failed) {
            lastProblem = result;
          }
          await _persist(true, Map.of(_pending)..remove(item.slot));
        });
      } catch (_) {
        _retryAt[item.kind] = DateTime.now().add(const Duration(seconds: 30));
        return;
      } finally {
        if (identical(_abort, abort)) _abort = null;
        if (!abort.isCompleted) abort.complete();
      }
    }
  }

  void pauseTransmission() {
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  @override
  void dispose() {
    _disposed = true;
    pauseTransmission();
    super.dispose();
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'lyric_text_edits.dart';
import 'lyric_timing.dart';
import 'server_config.dart';

enum LyricTimingProposalResult {
  pending,
  accepted,
  rejected,
  versionConflict,
  unavailable,
  rateLimited,
  failed,
}

/// Sends explicit editor requests and already-persisted outbox entries.
class LyricTimingProposalClient {
  LyricTimingProposalClient({
    http.Client? client,
    String? serverBase,
    this.timeout = const Duration(seconds: 4),
  }) : _client = client ?? http.Client(),
       _serverBase = serverBase ?? configuredServerBaseUrl;

  final http.Client _client;
  final String _serverBase;
  final Duration timeout;

  Future<bool> supportsProposals() =>
      _supports('api/lyric-timing-proposals/', 'lyric_timing_proposals');

  Future<bool> supportsTextProposals() =>
      _supports('api/lyric-text-proposals/', 'lyric_text_proposals');

  Future<bool> _supports(String path, String capability) async {
    try {
      final response = await _request('GET', path);
      if (response.statusCode != HttpStatus.ok) return false;
      final body = jsonDecode(response.body);
      return body is Map && body[capability] == 1;
    } catch (_) {
      // Older, offline or unrelated servers do not expose the action.
      return false;
    }
  }

  Future<LyricTimingProposalResult> submit(LyricTimingCorrection correction) =>
      _submit('api/tracks/${correction.trackId}/lyric-timing-proposals/', {
        'audio_sha256': correction.audioSha256,
        'lrc_sha256': correction.lrcSha256,
        'advance_ms': correction.advanceMilliseconds,
      });

  Future<LyricTimingProposalResult> submitText(LyricTextCorrection correction) {
    final indices = correction.edits.keys.toList()..sort();
    return _submit('api/tracks/${correction.trackId}/lyric-text-proposals/', {
      'audio_sha256': correction.audioSha256,
      'lrc_sha256': correction.lrcSha256,
      'edits': [
        for (final index in indices)
          {'line_index': index, 'text': correction.edits[index]!},
      ],
    });
  }

  Future<LyricTimingProposalResult> submitQueued(
    int trackId,
    String endpoint,
    Map<String, Object> body,
    Future<void> abort,
  ) {
    if (!const {
      'lyric-timing-proposals',
      'lyric-text-proposals',
      'track-details-proposals',
    }.contains(endpoint)) {
      return Future.value(LyricTimingProposalResult.failed);
    }
    return _submit('api/tracks/$trackId/$endpoint/', body, abort: abort);
  }

  Future<LyricTimingProposalResult> _submit(
    String path,
    Map<String, Object> body, {
    Future<void>? abort,
  }) async {
    try {
      final response = await _request('POST', path, body: body, abort: abort);
      return switch (response.statusCode) {
        HttpStatus.ok || HttpStatus.created => switch (jsonDecode(
          response.body,
        )) {
          {'status': 'pending'} => LyricTimingProposalResult.pending,
          {'status': 'accepted'} => LyricTimingProposalResult.accepted,
          {'status': 'rejected'} => LyricTimingProposalResult.rejected,
          _ => LyricTimingProposalResult.failed,
        },
        HttpStatus.conflict => LyricTimingProposalResult.versionConflict,
        HttpStatus.tooManyRequests => LyricTimingProposalResult.rateLimited,
        HttpStatus.notFound ||
        >= 500 && < 600 => LyricTimingProposalResult.unavailable,
        _ => LyricTimingProposalResult.failed,
      };
    } on FormatException {
      return LyricTimingProposalResult.failed;
    } on Exception {
      return LyricTimingProposalResult.unavailable;
    }
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, Object>? body,
    Future<void>? abort,
  }) async {
    final cancel = Completer<void>();
    final request = http.AbortableRequest(
      method,
      buildServerUriForBase(_serverBase, path),
      abortTrigger: abort == null
          ? cancel.future
          : Future.any([cancel.future, abort]),
    )..followRedirects = false;
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      return await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } finally {
      cancel.complete();
    }
  }

  void close() => _client.close();
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

final class TrackSearchResult {
  const TrackSearchResult._({
    required this.videoId,
    required this.title,
    required this.channel,
    this.durationSeconds,
  });

  final String videoId;
  final String title;
  final String channel;
  final int? durationSeconds;

  Uri get source => Uri.https('www.youtube.com', '/watch', {'v': videoId});
}

final class TrackSearchFailure implements Exception {
  const TrackSearchFailure(this.messageKey);

  final String messageKey;
}

final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

Future<List<TrackSearchResult>> searchYouTubeTracks(
  http.Client client,
  Uri endpoint,
) async {
  final http.Response response;
  try {
    response = await client.get(endpoint).timeout(const Duration(seconds: 25));
  } on TimeoutException {
    throw const TrackSearchFailure('connection_timeout');
  } on http.ClientException {
    throw const TrackSearchFailure('server_unavailable');
  }
  if (response.statusCode != HttpStatus.ok) {
    throw TrackSearchFailure(switch (response.statusCode) {
      HttpStatus.notFound => 'search_youtube_update_server',
      HttpStatus.badRequest => 'search_youtube_bad_query',
      HttpStatus.tooManyRequests => 'search_youtube_busy',
      HttpStatus.badGateway => 'search_youtube_unavailable',
      _ => 'server_unavailable',
    });
  }
  try {
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is Map && data['results'] is List) {
      final rows = data['results'] as List;
      final results = <TrackSearchResult>[];
      final seen = <String>{};
      for (final row in rows.take(8).whereType<Map>()) {
        final id = row['video_id'];
        final title = row['title'];
        if (id is! String ||
            id.length != 11 ||
            !_videoId.hasMatch(id) ||
            title is! String ||
            title.trim().isEmpty ||
            !seen.add(id)) {
          continue;
        }
        final channel = row['channel'];
        final duration = row['duration_seconds'];
        results.add(
          TrackSearchResult._(
            videoId: id,
            title: title.trim(),
            channel: channel is String ? channel.trim() : '',
            durationSeconds: duration is int && duration > 0 ? duration : null,
          ),
        );
      }
      if (results.isNotEmpty || rows.isEmpty) return results;
    }
  } on FormatException {
    // Older servers and proxies may return HTML instead of a search response.
  }
  throw const TrackSearchFailure('server_unavailable');
}

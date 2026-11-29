import 'listening_statistics.dart';
import 'local_music_catalog.dart';

/// Resolves the ranked snapshot against the current library. Historical
/// titles are for display only; they cannot identify a recording.
({List<int> trackIds, int missing}) resolveStatisticsPlaylist(
  Iterable<StatisticsRank> ranking,
  Iterable<dynamic> library,
) {
  final rankedKeys = <String>[];
  final trackKeys = <int, String>{};
  final sourceKeys = <String, String>{};
  final localKeys = <String>{};
  for (final rank in ranking) {
    var key = rank.key;
    if (key.startsWith('source:')) {
      final source = key.substring('source:'.length).trim();
      key = 'source:$source';
      if (source.isNotEmpty) sourceKeys[source] = key;
    } else if (key.startsWith('track:')) {
      final id = int.tryParse(key.substring('track:'.length));
      if (id != null && id > 0 && key == 'track:$id') trackKeys[id] = key;
    } else if (key.startsWith('local:')) {
      localKeys.add(key);
    }
    rankedKeys.add(key);
  }

  // Only keep library rows that can satisfy the ranking. A later row of the
  // same ID may remove a previous match; the playlist renderer uses that row.
  final candidates = <int, ({String? direct, String? source})>{};
  if (trackKeys.isNotEmpty || sourceKeys.isNotEmpty || localKeys.isNotEmpty) {
    for (final track in library) {
      if (track is! Map) continue;
      final id = track['id'];
      if (id is! int || id == 0) continue;
      String? direct, source;
      if (id < 0) {
        if (localKeys.isNotEmpty) {
          final key = track['local_key'];
          if (key is String &&
              localKeys.contains(key) &&
              localTrackDigest(track) != null) {
            direct = key;
          }
        }
      } else {
        direct = trackKeys[id];
        if (sourceKeys.isNotEmpty) {
          source = sourceKeys[track['source_id']?.toString().trim()];
        }
      }
      if (direct == null && source == null) {
        candidates.remove(id);
      } else {
        candidates[id] = (direct: direct, source: source);
      }
    }
  }

  final byKey = <String, int?>{};
  void index(String key, int id) {
    if (!byKey.containsKey(key)) {
      byKey[key] = id;
    } else if (byKey[key] != id) {
      byKey[key] = null; // A shared key does not identify either entry.
    }
  }

  for (final candidate in candidates.entries) {
    if (candidate.value.direct case final String key) index(key, candidate.key);
    if (candidate.value.source case final String key) index(key, candidate.key);
  }

  final ids = <int>{};
  var missing = 0;
  for (final key in rankedKeys) {
    final id = byKey[key];
    if (id == null) {
      missing++;
    } else {
      ids.add(id);
    }
  }
  return (trackIds: ids.toList(growable: false), missing: missing);
}

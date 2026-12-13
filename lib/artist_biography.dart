import 'dart:convert';

import 'package:crypto/crypto.dart';

String artistBiography(Map? artist) {
  final text = artist?['bio'];
  return text is String ? text.trim() : '';
}

// Remember which list text the detail request superseded. A later edit in
// the list still wins. Only mismatched, non-empty versions need a marker.
const _superseded = '_supersededListBio';
const _supersededLinks = '_supersededListRelations';

bool artistRelationsChanged(Map? before, Map after) {
  final a = before?['relations'];
  final b = after['relations'];
  if (identical(a, b)) return false;
  if (a is! List || b is! List || a.length != b.length) return true;
  return a.isNotEmpty && jsonEncode(a) != jsonEncode(b);
}

String _fingerprint(String text) =>
    sha256.convert(utf8.encode(text)).toString();

/// Keep the full response on disk for startup without a track catalog.
/// Open artist routes only need their own track lists during that fallback.
Map<String, dynamic> artistPageData(
  Map<String, dynamic> snapshot, {
  required bool useCatalog,
}) {
  if (!useCatalog ||
      (!snapshot.containsKey('tracks') && !snapshot.containsKey('albums'))) {
    return snapshot;
  }
  return Map.of(snapshot)
    ..remove('tracks')
    ..remove('albums');
}

Map<String, dynamic> artistDetailSnapshot(
  Map<String, dynamic> response,
  Map? current,
  Map? initial,
) {
  final details = withCachedArtistInfo(response, current);
  final summary = artistBiography(initial);
  final bio = artistBiography(details);
  final links = initial?['relations'];
  return {
    ...details,
    if (summary.isNotEmpty && bio.isNotEmpty && summary != bio)
      _superseded: _fingerprint(summary),
    if (links is List &&
        details['relations'] is List &&
        artistRelationsChanged(initial, details))
      _supersededLinks: _fingerprint(jsonEncode(links)),
  };
}

Map<String, dynamic> mergeArtistSummary(
  Map<String, dynamic> details,
  Map<String, dynamic> summary,
) {
  if (details['id'] != null &&
      summary['id'] != null &&
      details['id'] != summary['id']) {
    return summary;
  }
  final marker = details[_superseded];
  final bio = artistBiography(summary);
  final merged = {...details, ...withCachedArtistInfo(summary, details)};
  final links = summary['relations'];
  final oldLinks = details[_supersededLinks];
  if (oldLinks != null && links is List) {
    if (oldLinks == _fingerprint(jsonEncode(links))) {
      merged['relations'] = details['relations'];
    } else {
      merged.remove(_supersededLinks);
    }
  }
  if (marker != null && bio.isNotEmpty) {
    if (artistBiography(details).isNotEmpty && marker == _fingerprint(bio)) {
      merged['bio'] = details['bio'];
    } else {
      merged.remove(_superseded);
    }
  }
  return merged;
}

/// Older servers omit relations. An explicit [] revokes previous links.
Map<String, dynamic> withCachedArtistInfo(
  Map<String, dynamic> incoming,
  Map? cached,
) {
  if (cached == null) return incoming;
  if (incoming['id'] != null &&
      cached['id'] != null &&
      incoming['id'] != cached['id']) {
    return incoming;
  }
  final keepBio =
      artistBiography(incoming).isEmpty && artistBiography(cached).isNotEmpty;
  final keepLinks =
      incoming['relations'] is! List && cached['relations'] is List;
  if (!keepBio && !keepLinks) return incoming;
  return {
    ...incoming,
    if (keepBio) 'bio': cached['bio'],
    if (keepLinks) 'relations': cached['relations'],
  };
}

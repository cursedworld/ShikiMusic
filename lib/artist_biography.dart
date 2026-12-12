import 'dart:convert';

import 'package:crypto/crypto.dart';

String artistBiography(Map? artist) {
  final text = artist?['bio'];
  return text is String ? text.trim() : '';
}

// Remember which list text the detail request superseded. A later edit in
// the list still wins. Only mismatched, non-empty versions need a marker.
const _superseded = '_supersededListBio';

String _fingerprint(String text) =>
    sha256.convert(utf8.encode(text)).toString();

Map<String, dynamic> artistDetailSnapshot(
  Map<String, dynamic> response,
  Map? current,
  Map? initial,
) {
  final details = withCachedBiography(response, current);
  final summary = artistBiography(initial);
  final bio = artistBiography(details);
  if (summary.isEmpty || bio.isEmpty || summary == bio) return details;
  return {...details, _superseded: _fingerprint(summary)};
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
  final merged = {...details, ...withCachedBiography(summary, details)};
  if (marker != null && bio.isNotEmpty) {
    if (artistBiography(details).isNotEmpty && marker == _fingerprint(bio)) {
      merged['bio'] = details['bio'];
    } else {
      merged.remove(_superseded);
    }
  }
  return merged;
}

/// Keep only the missing biography. Album and track snapshots must still
/// follow the current response, even when it contains an empty list.
Map<String, dynamic> withCachedBiography(
  Map<String, dynamic> incoming,
  Map? cached,
) {
  if (cached == null ||
      artistBiography(incoming).isNotEmpty ||
      artistBiography(cached).isEmpty) {
    return incoming;
  }
  if (incoming['id'] != null &&
      cached['id'] != null &&
      incoming['id'] != cached['id']) {
    return incoming;
  }
  return {...incoming, 'bio': cached['bio']};
}

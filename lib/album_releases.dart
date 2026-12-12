typedef _Identity = (String, String);

final _numericId = RegExp(r'^[1-9][0-9]{0,79}$');
final _musicBrainzId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Aliases for display only. An album can link two providers, but if any
/// part of the chain disagrees, keep the whole set of editions separate.
Map<int, int> albumReleaseAliases(Iterable<dynamic> tracks) {
  final identities = <int, Set<_Identity>>{};
  final members = <_Identity, Set<int>>{};
  for (final track in tracks) {
    final album = track is Map ? track['album'] : null;
    if (album is! Map) continue;
    final id = album['id'];
    if (id is! int || id <= 0) continue;
    final date = album['release_date'];
    // Dates can veto a match, but must never establish one.
    if (date is String && date.isNotEmpty) {
      (identities[id] ??= {}).add(('date', date));
    }
    final ids = album['catalog_ids'];
    if (ids is! Map || ids.isEmpty) continue;
    for (final provider in const ['itunes', 'deezer', 'musicbrainz']) {
      final value = ids[provider];
      if (value is! int && value is! String) continue;
      final raw = value.toString().toLowerCase();
      final format = provider == 'musicbrainz' ? _musicBrainzId : _numericId;
      if (!format.hasMatch(raw)) continue;
      final key = (provider, raw);
      (identities[id] ??= {}).add(key);
      (members[key] ??= {}).add(id);
    }
  }

  final aliases = <int, int>{};
  final visited = <int>{};
  final candidates = [
    for (final ids in members.values)
      if (ids.length > 1) ids.first,
  ];
  for (final start in candidates) {
    if (!visited.add(start)) continue;
    final group = [start];
    final known = <String, String>{};
    var conflict = false;
    var first = start;
    for (var i = 0; i < group.length; i++) {
      final id = group[i];
      if (id < first) first = id;
      for (final key in identities[id]!) {
        final (provider, value) = key;
        if ((known[provider] ??= value) != value) conflict = true;
        final linked = members.remove(key);
        if (linked != null) group.addAll(linked.where(visited.add));
      }
    }
    if (!conflict) {
      for (final id in group) {
        if (id != first) aliases[id] = first;
      }
    }
  }
  return aliases;
}

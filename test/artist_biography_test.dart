import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/artist_biography.dart';

void main() {
  const project = {'id': 2, 'name': 'Second', 'kind': 'same_person'};
  const summary = {
    'id': 1,
    'relations': [project],
  };
  const removed = {'id': 1, 'relations': []};

  test('artist screen keeps discography only for the offline fallback', () {
    final snapshot = {
      ...summary,
      'tracks': [
        {'id': 1},
      ],
      'albums': [
        {'id': 2},
      ],
    };
    expect(artistPageData(snapshot, useCatalog: true), summary);
    expect(artistPageData(snapshot, useCatalog: false), same(snapshot));
    expect(snapshot['tracks'], isNotEmpty);
    expect(snapshot['albums'], isNotEmpty);
  });

  test(
    'offline reopen does not restore a relation removed in artist details',
    () {
      final snapshot = artistDetailSnapshot(removed, summary, summary);
      expect(mergeArtistSummary(snapshot, summary)['relations'], isEmpty);
      final updated = mergeArtistSummary(snapshot, {
        'id': 1,
        'relations': [
          {...project, 'name': 'New name'},
        ],
      });
      expect(updated['relations'].single['name'], 'New name');
    },
  );

  test(
    'a missing field keeps cached links but a fresh empty list clears them',
    () {
      final snapshot = artistDetailSnapshot({'id': 1}, summary, summary);
      expect(snapshot['relations'], [project]);
      expect(mergeArtistSummary(snapshot, removed)['relations'], isEmpty);
      expect(
        artistDetailSnapshot({'id': 2}, summary, null)['relations'],
        isNull,
      );
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/album_releases.dart';

void main() {
  Map song(int album, Map ids, {String? date}) => {
    'album': {'id': album, 'catalog_ids': ids, 'release_date': date},
  };

  test('a verified provider link works in either catalog order', () {
    final tracks = [
      song(3, {'itunes': '10'}),
      song(1, {'deezer': 22}),
      song(2, {'itunes': 10, 'deezer': '22'}),
      song(4, {'deezer': '10'}),
    ];
    for (final order in [tracks, tracks.reversed]) {
      expect(albumReleaseAliases(order), {2: 1, 3: 1});
    }
  });

  test('conflicting editions cannot be joined via a partial match', () {
    final tracks = [
      song(1, {'itunes': 10, 'deezer': 21}),
      song(2, {'itunes': 10}),
      song(3, {'itunes': 10, 'deezer': 22}),
      song(4, {'itunes': 11}, date: '2020-01-01'),
      song(5, {'itunes': 11}, date: '2024-01-01'),
    ];
    expect(albumReleaseAliases(tracks), isEmpty);
    expect(albumReleaseAliases(tracks.reversed), isEmpty);
  });

  test(
    'conflicting dates on repeated album rows never depend on track order',
    () {
      final tracks = [
        song(1, {'itunes': 10}, date: '2020-01-01'),
        song(1, {'itunes': 10}, date: '2024-01-01'),
        song(2, {'itunes': 10}, date: '2024-01-01'),
      ];
      expect(albumReleaseAliases(tracks), isEmpty);
      expect(albumReleaseAliases(tracks.reversed), isEmpty);
    },
  );

  test('unknown providers, placeholder IDs and local albums cannot link', () {
    for (final value in [null, false, '', 0, -1, 'unknown', 'null', ' ']) {
      expect(
        albumReleaseAliases([
          for (final id in [1, 2, -1])
            song(id, {'other': 123, 'itunes': value}),
        ]),
        isEmpty,
        reason: 'value: $value',
      );
    }
    expect(
      albumReleaseAliases([
        song(-1, {'deezer': 1}),
        song(1, {'deezer': 1}),
      ]),
      isEmpty,
    );
  });
}

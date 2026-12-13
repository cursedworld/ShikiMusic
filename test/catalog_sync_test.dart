import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/catalog_sync.dart';
import 'package:shiki/widgets/catalog_sync_button.dart';

void main() {
  test('catalog shares repeated bios without sharing mutable artist data', () {
    final bio = 'Биография исполнителя. ' * 20;
    final artist = {'id': 1, 'name': 'Artist', 'bio': bio};
    final rows = [
      for (var i = 1; i <= 2; i++)
        {
          'id': i,
          'title': 'Track $i',
          'artists': [artist],
          'album': {'artist': artist},
        },
    ];
    final tracks = decodeTrackCatalog(utf8.encode(jsonEncode(rows)));
    expect(tracks, rows);
    final first = tracks.first['artists'][0];
    final second = tracks.last['album']['artist'];
    expect(second['bio'], same(first['bio']));
    first['name'] = 'Edited';
    expect(second['name'], 'Artist');
  });

  test('saved text shares only exact matches with the live catalog', () async {
    final text = 'Сохранённый текст 🎧' * 10;
    final catalog = [
      {'id': 1, 'lyrics': text},
    ];
    final rows = [
      ...catalog,
      {'id': 1, 'lyrics': '$text!'},
    ];
    final dir = await Directory.systemTemp.createTemp('catalog_state_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/state.json');
    await file.writeAsBytes([
      0xef,
      0xbb,
      0xbf,
      ...utf8.encode(jsonEncode(rows)),
    ]);
    final saved = await readLibraryJson(file, catalog: catalog) as List;
    expect(saved, rows);
    expect(saved.first['lyrics'], same(text));
  });

  test(
    'file reader handles split UTF-8 and rejects partial snapshots',
    () async {
      final dir = await Directory.systemTemp.createTemp('catalog_read_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/catalog.json');
      final rows = [
        {'bio': '${'a' * 65525}🎧Я'},
      ];
      await file.writeAsString(jsonEncode(rows));
      expect(await readLibraryJson(file), rows);
      await file.writeAsString('[{"title":');
      await expectLater(readLibraryJson(file), throwsFormatException);
    },
  );

  test('validates whole catalog before replacing cached tracks', () {
    final cache = [
      for (var i = 1; i <= 129; i++) {'id': i, 'title': 'Track $i'},
    ];
    final fresh = [
      for (var i = 1; i <= 132; i++) {'id': i, 'title': 'Track $i'},
    ];
    expect(decodeTrackCatalog(utf8.encode(jsonEncode(fresh))).length, 132);
    for (final invalid in [
      [],
      {'detail': 'error'},
      [
        ...cache,
        {'id': 130, 'title': 'broken', 'artists': 'not a list'},
      ],
      [...cache, cache.first],
      [null],
    ]) {
      expect(
        () => decodeTrackCatalog(
          utf8.encode(jsonEncode(invalid)),
          hasCachedTracks: true,
        ),
        throwsFormatException,
      );
      expect(cache.length, 129);
    }
    expect(decodeTrackCatalog(utf8.encode('[]')), isEmpty);
    expect(
      () => decodeTrackCatalog(utf8.encode('{bad')),
      throwsFormatException,
    );
  });

  test(
    'failures never advance last successful check; repeated errors are quiet',
    () {
      final status = CatalogSyncStatus();
      addTearDown(status.dispose);
      final checked = DateTime(2026, 10, 26, 12);
      status.succeeded(at: checked);
      status.checking();
      status.failed(TimeoutException('offline'));
      expect(status.phase, CatalogSyncPhase.offline);
      expect(status.lastSuccess, checked);
      var changes = 0;
      status.addListener(() => changes++);
      status.failed(const SocketException('offline'));
      expect(changes, 0);
      status.failed(const FormatException('bad JSON'));
      expect(status.phase, CatalogSyncPhase.error);
      expect(changes, 1);
      expect(status.lastSuccess, checked);
      status.succeeded(at: checked.add(const Duration(seconds: 12)));
      expect(status.phase, CatalogSyncPhase.synced);
    },
  );

  testWidgets(
    'offline status remains actionable without animation or snackbar',
    (tester) async {
      final status = CatalogSyncStatus()
        ..failed(const SocketException('offline'));
      addTearDown(status.dispose);
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogSyncButton(
              status: status,
              onRefresh: () => refreshes++,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('catalog_sync')));
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      status.checking();
      await tester.pump();
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shiki/downloaded_only.dart';
import 'package:shiki/globals.dart';
import 'package:shiki/local_music_catalog.dart';
import 'package:shiki/localization.dart';
import 'package:shiki/screens/artist_screen.dart';

const _previewFont = String.fromEnvironment('SHIKI_UI_FONT');
const _previewFontFamily = 'ArtistFixture';

Future<void> settleImages(WidgetTester tester) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
    if (PaintingBinding.instance.imageCache.pendingImageCount == 0) return;
  }
  fail('Local images did not finish loading.');
}

Future<void> saveArtistPreview(WidgetTester tester, String name) async {
  const directory = String.fromEnvironment('SHIKI_UI_PREVIEW_DIR');
  if (directory.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('artist_preview')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final target = File('$directory/$name.png');
      await target.parent.create(recursive: true);
      await target.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(() async {
    // Optional local fonts make generated previews readable; CI needs no fonts.
    for (final font in [
      (_previewFontFamily, _previewFont),
      ('MaterialIcons', const String.fromEnvironment('SHIKI_UI_ICON_FONT')),
    ]) {
      if (font.$2.isEmpty) continue;
      final loader = FontLoader(font.$1)
        ..addFont(
          File(
            font.$2,
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await loader.load();
    }
  });
  late Directory directory;
  late String previousLocalPath;
  late dynamic previousTrack;
  late bool previousPlaying;
  late String? previousBackground;
  late ChangeNotifier libraryChanges;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('shiki_artist_test_');
    previousLocalPath = globalLocalPath;
    previousTrack = activeTrackNotifier.value;
    previousPlaying = isPlayingNotifier.value;
    previousBackground = customBackgroundNotifier.value;
    customBackgroundNotifier.value = null;
    globalLocalPath = directory.path;
    activeTrackNotifier.value = null;
    isPlayingNotifier.value = false;
    libraryChanges = ChangeNotifier();
    clearCoverCache();
    final cover = img.encodePng(img.Image(width: 16, height: 16));
    for (final id in [1001, 1002]) {
      File('${directory.path}/cover_$id.jpg').writeAsBytesSync(cover);
    }
  });

  tearDown(() async {
    libraryChanges.dispose();
    clearCoverCache();
    globalLocalPath = previousLocalPath;
    activeTrackNotifier.value = previousTrack;
    isPlayingNotifier.value = previousPlaying;
    customBackgroundNotifier.value = previousBackground;
    final path = directory.absolute.path;
    final prefix =
        '${Directory.systemTemp.absolute.path}${Platform.pathSeparator}shiki_artist_test_';
    if (!path.startsWith(prefix)) throw StateError('Unexpected test directory');
    // FileImage can briefly retain a Windows file handle after widget disposal.
    for (var attempt = 0; ; attempt++) {
      try {
        await directory.delete(recursive: true);
        break;
      } on FileSystemException {
        if (attempt == 9) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  });

  Map<String, dynamic> track(int id, String title) => {
    'id': id,
    'title': title,
    'artists': [],
    'album': <String, dynamic>{
      'id': 10,
      'title': 'Album',
      'cover': 'http://localhost/covers/cover.jpg',
      'artist': {'id': 7, 'name': 'Artist'},
    },
  };

  Widget screen({
    int artistId = 7,
    required http.Client client,
    required List<dynamic> Function() getTracks,
    bool Function(dynamic)? isDownloaded,
    bool Function(int)? isDownloading,
    bool Function(int)? isFavorited,
    Future<void> Function(List<dynamic>)? onDownloadAlbum,
    Future<void> Function(List<int>)? onToggleFavorites,
    Future<bool> Function(int, List<int>)? onAddToPlaylist,
    Future<bool> Function(List<int>)? onCreatePlaylist,
    void Function(List<dynamic>, int)? onPlayTrack,
    ValueChanged<List<dynamic>>? onPlayNext,
    void Function(dynamic)? onDeleteDownloadedTrack,
    Map<String, dynamic>? initialArtistData,
    void Function(int, String)? onOpenArtist,
    TransitionBuilder? builder,
  }) => MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: builder,
    theme: _previewFont.isEmpty
        ? null
        : ThemeData(
            brightness: Brightness.dark,
            fontFamily: _previewFontFamily,
          ),
    home: ArtistScreen(
      artistId: artistId,
      artistName: 'Artist',
      initialArtistData: initialArtistData,
      onOpenArtist: onOpenArtist,
      getAllTracks: getTracks,
      onPlayTrack: onPlayTrack ?? (_, _) {},
      canPlayNext: () => onPlayNext != null,
      onPlayNext: onPlayNext,
      onToggleFavorite: (_) {},
      onToggleFavorites: onToggleFavorites,
      getPlaylists: () => {42: 'Target playlist'},
      onAddToPlaylist: onAddToPlaylist,
      onCreatePlaylist: onCreatePlaylist,
      onDownloadTrack: (_) {},
      onDownloadAlbum: onDownloadAlbum,
      onDeleteDownloadedTrack: onDeleteDownloadedTrack ?? (_) {},
      isTrackDownloaded: isDownloaded ?? (_) => false,
      isTrackFavorited: isFavorited ?? (_) => false,
      isDownloading: isDownloading ?? (_) => false,
      libraryChanges: libraryChanges,
      httpClient: client,
    ),
  );

  void largeViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  const lastAlbumTitle =
      'Последний альбом с длинным названием на несколько строк';

  List<Map<String, dynamic>> albumTracks(int count) => [
    for (var i = 0; i < count; i++)
      track(2000 + i, 'Track ${i + 1}')
        ..['album'] = {
          'id': 2000 + i,
          'title': i == count - 1 ? lastAlbumTitle : 'Album ${i + 1}',
          'artist': {'id': 7, 'name': 'Artist'},
        },
  ];

  final albumList = find.byWidgetPredicate(
    (w) => w is ListView && w.scrollDirection == Axis.horizontal,
  );
  final previousAlbums = find.widgetWithIcon(
    IconButton,
    Icons.chevron_left_rounded,
  );
  final nextAlbums = find.widgetWithIcon(
    IconButton,
    Icons.chevron_right_rounded,
  );

  void expectLastAlbumInView(WidgetTester tester, int count) {
    final card = tester.getRect(
      find.byKey(ValueKey('artist_album_${1999 + count}')),
    );
    final viewport = tester.getRect(albumList);
    expect(card.left, greaterThanOrEqualTo(viewport.left));
    expect(card.right, lessThanOrEqualTo(viewport.right));
    expect(card.bottom, lessThanOrEqualTo(viewport.bottom));
  }

  testWidgets(
    'desktop arrows reveal the whole last album and return to the start',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(768, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final client = MockClient((_) async => http.Response('{}', 404));
      addTearDown(client.close);
      final tracks = albumTracks(17);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('artist_preview'),
          child: screen(client: client, getTracks: () => tracks),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<IconButton>(previousAlbums).onPressed, isNull);
      expect(
        tester.getBottomRight(nextAlbums).dy,
        lessThanOrEqualTo(tester.getTopLeft(albumList).dy),
      );
      final before = tester
          .getTopLeft(find.byKey(const ValueKey('artist_album_2000')))
          .dx;
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<IconButton>() ==
            tester.widget(nextAlbums)) {
          break;
        }
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(previousAlbums).onPressed, isNotNull);

      for (
        var i = 0;
        i < 8 && tester.widget<IconButton>(nextAlbums).onPressed != null;
        i++
      ) {
        await tester.tap(nextAlbums);
        await tester.pumpAndSettle();
      }
      expect(tester.widget<IconButton>(nextAlbums).onPressed, isNull);
      expectLastAlbumInView(tester, tracks.length);
      await saveArtistPreview(tester, 'artist_albums_end');
      for (
        var i = 0;
        i < 8 && tester.widget<IconButton>(previousAlbums).onPressed != null;
        i++
      ) {
        await tester.tap(previousAlbums);
        await tester.pumpAndSettle();
      }
      expect(tester.widget<IconButton>(previousAlbums).onPressed, isNull);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('artist_album_2000'))).dx,
        before,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'album arrows follow overflow after resizing the desktop window',
    (tester) async {
      largeViewport(tester);
      final client = MockClient((_) async => http.Response('{}', 404));
      addTearDown(client.close);
      final tracks = albumTracks(6);
      final oldLanguage = languageNotifier.value;
      addTearDown(() => languageNotifier.value = oldLanguage);
      await tester.pumpWidget(screen(client: client, getTracks: () => tracks));
      await tester.pumpAndSettle();
      expect(nextAlbums, findsNothing);

      tester.view.physicalSize = const Size(620, 1000);
      for (final (lang, previous, next) in [
        ('ru', 'Предыдущие альбомы', 'Следующие альбомы'),
        ('en', 'Previous albums', 'Next albums'),
        ('ja', '前のアルバムへ', '次のアルバムへ'),
      ]) {
        languageNotifier.value = lang;
        libraryChanges.notifyListeners();
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(previousAlbums).tooltip, previous);
        expect(tester.widget<IconButton>(nextAlbums).tooltip, next);
      }
      await tester.tap(nextAlbums);
      await tester.pumpAndSettle();
      expectLastAlbumInView(tester, tracks.length);
      expect(tester.widget<IconButton>(nextAlbums).onPressed, isNull);

      tester.view.physicalSize = const Size(1440, 1000);
      await tester.pumpAndSettle();
      expect(previousAlbums, findsNothing);
      expect(nextAlbums, findsNothing);
      expectLastAlbumInView(tester, tracks.length);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets(
    'on Android a swipe reveals the entire last album and its full title',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 1100);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final client = MockClient((_) async => http.Response('{}', 404));
      addTearDown(client.close);
      final tracks = albumTracks(12);
      await tester.pumpWidget(
        screen(
          client: client,
          getTracks: () => tracks,
          builder: (context, child) => TooltipVisibility(
            visible: false,
            child: MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(previousAlbums, findsNothing);
      expect(nextAlbums, findsNothing);
      for (var i = 0; i < 10; i++) {
        await tester.drag(albumList, const Offset(-230, 0));
        await tester.pumpAndSettle();
      }
      expect(tester.widget<Text>(find.text(lastAlbumTitle)).maxLines, 2);
      expectLastAlbumInView(tester, tracks.length);
      await tester.tap(find.byKey(const ValueKey('artist_album_2011')));
      await tester.pumpAndSettle();
      final title = find.text('${tr('albums_title')}: $lastAlbumTitle');
      final vertical = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(title, 180, scrollable: vertical);
      expect(
        tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
        isFalse,
      );
      expect(tester.getSize(title).width, greaterThan(250));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('artist_track_2011')),
        180,
        scrollable: vertical,
      );
      expect(find.text('Track 12'), findsOneWidget);
      expect(find.text('Track 1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('desktop density changes artist tracks but not album cards', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final oldDensity = compactTrackListNotifier.value;
    compactTrackListNotifier.value = false;
    largeViewport(tester);
    final client = MockClient((_) async => http.Response('{}', 404));
    addTearDown(client.close);
    final tracks = [track(1001, 'First'), track(1002, 'Second')];
    final widget = screen(
      client: client,
      getTracks: () => tracks,
      initialArtistData: {'id': 7, 'name': 'Artist', 'bio': ''},
    );
    try {
      await tester.pumpWidget(widget);
      await tester.pumpAndSettle();
      final album = find.text('Album').first;
      final row = find.byKey(const ValueKey('artist_track_1001'));
      final like = find.byKey(const ValueKey('artist_favorite_1001'));
      final regularHeight = tester.getSize(row).height;
      final albumRect = tester.getRect(album);
      final likeSize = tester.getSize(like);
      compactTrackListNotifier.value = true;
      libraryChanges.notifyListeners();
      await tester.pumpAndSettle();
      expect(regularHeight - tester.getSize(row).height, closeTo(6, 0.1));
      expect(tester.getSize(like), likeSize);
      expect(tester.getRect(album), albumRect);
      final compactHeight = tester.getSize(row).height;
      await tester.tap(album);
      await tester.pumpAndSettle();
      expect(tester.getSize(row).height, compactHeight);
      await settleImages(tester);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    } finally {
      compactTrackListNotifier.value = oldDensity;
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final width in [375.0, 1440.0]) {
    testWidgets(
      'artist row selection batches likes and downloads at width $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final tracks = [track(1001, 'First'), track(1002, 'Second')];
        final favorites = <int>{1002};
        final favoriteBatches = <List<int>>[];
        final downloads = <int>[];
        final played = <int>[];
        final nextBatches = <List<int>>[];
        final added = <int>[];
        final created = <int>[];
        var deletes = 0;
        final client = MockClient((_) async => http.Response('{}', 404));
        addTearDown(client.close);
        await tester.pumpWidget(
          screen(
            client: client,
            getTracks: () => tracks,
            initialArtistData: {'id': 7, 'name': 'Artist', 'bio': ''},
            isFavorited: favorites.contains,
            isDownloaded: (_) => true,
            onToggleFavorites: (ids) async {
              favoriteBatches.add(List<int>.of(ids));
              if (ids.every(favorites.contains)) {
                favorites.removeAll(ids);
              } else {
                favorites.addAll(ids);
              }
            },
            onAddToPlaylist: (id, ids) async {
              expect(id, 42);
              added.addAll(ids);
              return true;
            },
            onCreatePlaylist: (ids) async {
              created.addAll(ids);
              return true;
            },
            onDownloadAlbum: (selected) async =>
                downloads.addAll(selected.map((t) => t['id'] as int)),
            onPlayTrack: (selected, _) =>
                played.addAll(selected.map((t) => t['id'] as int)),
            onPlayNext: (selected) =>
                nextBatches.add(selected.map((t) => t['id'] as int).toList()),
            onDeleteDownloadedTrack: (_) => deletes++,
          ),
        );
        await tester.pumpAndSettle();
        await settleImages(tester);
        if (width < 800) {
          await tester.longPress(find.text('First'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Second'));
        } else {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.tap(find.text('First'));
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.tap(find.text('Second'));
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.pumpAndSettle();
        expect(find.text('Выбрано: 2'), findsOneWidget);
        expect(played, isEmpty);
        final row = tester.widget<Container>(
          find.byKey(const ValueKey('artist_track_1001')),
        );
        expect(
          (row.decoration as BoxDecoration).color,
          Colors.black.withValues(alpha: 0.16),
        );
        await tester.tap(find.byKey(const ValueKey('artist_favorite_1002')));
        await tester.pumpAndSettle();
        expect(favoriteBatches, [
          [1001, 1002],
        ]);
        expect(favorites, {1001, 1002});
        await tester.tap(find.byKey(const ValueKey('selection_playlist')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target playlist'));
        await tester.pumpAndSettle();
        expect(added, [1001, 1002]);
        await tester.tap(
          find.byKey(const ValueKey('create_playlist_from_selection')),
        );
        await tester.pumpAndSettle();
        expect(created, [1001, 1002]);
        expect(find.text('Выбрано: 2'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('artist_download_1001')));
        await tester.pumpAndSettle();
        expect(downloads, [1001, 1002]);
        expect(deletes, 0);
        await tester.tap(find.byKey(const ValueKey('artist_play_next_1002')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Сыграть следующими'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('play_selection_next')));
        await tester.pumpAndSettle();
        expect(nextBatches, [
          [1001, 1002],
          [1001, 1002],
        ]);
        expect(played, isEmpty);
        expect(find.text('Выбрано: 2'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('play_track_selection')));
        await tester.pumpAndSettle();
        expect(played, [1001, 1002]);
        expect(find.text('Выбрано: 2'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await settleImages(tester);
      },
    );
  }

  Future<void> driveUntil(WidgetTester tester, Completer<void> signal) async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
      if (signal.isCompleted) return;
    }
    fail('Expected HTTP request was not made.');
  }

  testWidgets('playback and library changes update the open artist screen', (
    tester,
  ) async {
    largeViewport(tester);
    final requested = Completer<void>();
    final client = MockClient((_) async {
      requested.complete();
      return http.Response('', 503);
    });
    var tracks = <dynamic>[track(1001, 'First song')];
    var downloaded = false;
    var downloading = false;
    var favorited = false;

    addTearDown(client.close);
    await tester.pumpWidget(
      screen(
        client: client,
        getTracks: () => tracks,
        isDownloaded: (_) => downloaded,
        isDownloading: (_) => downloading,
        isFavorited: (_) => favorited,
      ),
    );
    await driveUntil(tester, requested);
    await tester.pump();
    expect(find.text('First song'), findsOneWidget);
    expect(find.byIcon(Icons.graphic_eq), findsNothing);

    activeTrackNotifier.value = tracks.first;
    isPlayingNotifier.value = true;
    await tester.pump();
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);

    isPlayingNotifier.value = false;
    downloading = true;
    favorited = true;
    libraryChanges.notifyListeners();
    await tester.pump();
    expect(find.byIcon(Icons.graphic_eq), findsNothing);
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.byIcon(Icons.download), findsNothing);

    downloading = false;
    downloaded = true;
    libraryChanges.notifyListeners();
    await tester.pump();
    expect(find.byIcon(Icons.download_done), findsOneWidget);

    tracks = [track(1002, 'Replacement song')];
    libraryChanges.notifyListeners();
    await tester.pump();
    expect(find.text('Replacement song'), findsOneWidget);
    expect(find.text('First song'), findsNothing);

    await settleImages(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  Future<void> waitForMetadata(WidgetTester tester) async {
    final state = tester.state(find.byType(ArtistScreen)) as dynamic;
    final idle = Completer<void>();
    unawaited(
      (state.metadataIdle as Future<void>).then((_) => idle.complete()),
    );
    await driveUntil(tester, idle);
    await tester.pump();
  }

  testWidgets(
    'blank biography cannot erase a cached manual edit on refresh or reopen',
    (tester) async {
      largeViewport(tester);
      final previous = downloadedOnly.value;
      addTearDown(() => downloadedOnly.value = previous);
      final file = File('${directory.path}/artist_details_7.json')
        ..writeAsStringSync(
          jsonEncode({
            'id': 7,
            'bio': 'Manual bio',
            'tracks': [track(1002, 'Old')],
          }),
        );
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          jsonEncode({'id': 7, 'bio': '  ', 'tracks': []}),
          200,
        );
      });
      addTearDown(client.close);
      for (final offline in [false, true]) {
        downloadedOnly.value = offline;
        await tester.pumpWidget(
          screen(
            client: client,
            initialArtistData: {'id': 7, 'name': 'Artist', 'bio': null},
            getTracks: () => [track(1001, 'Current')],
          ),
        );
        await waitForMetadata(tester);
        expect(requests, 1);
        final saved = jsonDecode(file.readAsStringSync());
        expect(saved['bio'], 'Manual bio');
        expect(saved['tracks'], isEmpty);
        expect(
          find.text('Manual bio'),
          findsOneWidget,
          reason: 'offline: $offline',
        );
        if (offline) {
          file.writeAsStringSync('{"id":7,"bio":""}');
          libraryChanges.notifyListeners();
          await waitForMetadata(tester);
          expect(find.text('Manual bio'), findsOneWidget);
        }
        await settleImages(tester);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'offline reopen keeps a newer detail biography over an older list',
    (tester) async {
      largeViewport(tester);
      final previous = downloadedOnly.value;
      addTearDown(() => downloadedOnly.value = previous);
      final client = MockClient(
        (_) async => http.Response(
          '{"id":7,"name":"Artist","bio":"New manual bio"}',
          200,
        ),
      );
      addTearDown(client.close);
      for (final (offline, listBio, expected) in [
        (false, 'Previous bio', 'New manual bio'),
        (true, 'Previous bio', 'New manual bio'),
        (true, 'Later edit', 'Later edit'),
      ]) {
        downloadedOnly.value = offline;
        await tester.pumpWidget(
          screen(
            client: client,
            initialArtistData: {'id': 7, 'name': 'Artist', 'bio': listBio},
            getTracks: () => [track(1001, 'Current')],
          ),
        );
        await waitForMetadata(tester);
        expect(
          find.text(expected),
          findsOneWidget,
          reason: 'offline: $offline',
        );
        await settleImages(tester);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'library summary uses current releases and explicit credits offline',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = languageNotifier.value;
      final mode = downloadedOnly.value;
      addTearDown(() {
        languageNotifier.value = previous;
        downloadedOnly.value = mode;
      });
      downloadedOnly.value = true;
      final client = MockClient((_) => fail('Unexpected request'));
      addTearDown(client.close);
      final songs = albumTracks(2);
      for (final song in songs) {
        song['album']['catalog_ids'] = {'itunes': 123};
        song['artists'] = [
          {'id': 7, 'name': 'Artist'},
          {'id': 8, 'name': 'Guest'},
          {'name': 'Unverified'},
        ];
      }
      for (final (language, summary, guests) in [
        ('ru', 'Из медиатеки: 2 трека · 1 релиз', 'Другие исполнители: Guest'),
        (
          'en',
          'In your library: 2 tracks · 1 release',
          'Also on these tracks: Guest',
        ),
        ('ja', 'ライブラリ内：2曲・リリース1件', '共演：Guest'),
      ]) {
        languageNotifier.value = language;
        await tester.pumpWidget(
          screen(
            client: client,
            getTracks: () => [...songs, songs.first],
            initialArtistData: {'id': 7, 'tracks_count': 900, 'bio': ''},
          ),
        );
        await waitForMetadata(tester);
        expect(find.text(summary), findsOneWidget);
        expect(find.text(guests), findsOneWidget);
        expect(find.text(tr('artist_bio')), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'project names wrap in all languages and survive offline reopen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 1100);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = languageNotifier.value;
      final mode = downloadedOnly.value;
      addTearDown(() {
        languageNotifier.value = previous;
        downloadedOnly.value = mode;
      });
      const name = 'Very long project name that does not fit on one line';
      const project = {'id': 8, 'name': name, 'kind': 'same_person'};
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          jsonEncode({
            'id': 7,
            'relations': [
              project,
              project,
              null,
              {'id': 7, 'name': 'Self', 'kind': 'same_person'},
              {'id': 9, 'name': 'Member', 'kind': 'has_member'},
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      for (final (language, label) in [
        ('ru', 'Другие проекты'),
        ('en', 'Other projects'),
        ('ja', '別のプロジェクト'),
      ]) {
        languageNotifier.value = language;
        downloadedOnly.value = requests > 0;
        int? opened;
        await tester.pumpWidget(
          screen(
            client: client,
            getTracks: () => [
              track(1001, 'Song'),
              track(1002, 'Other song')..['album'] = {
                'id': 42,
                'title': 'Other album',
                'artist': {'id': 8, 'name': name},
              },
            ],
            onOpenArtist: (id, _) => opened = id,
          ),
        );
        await waitForMetadata(tester);
        expect(find.text(label), findsOneWidget);
        expect(find.text(name), findsOneWidget);
        expect(find.text('Self'), findsNothing);
        expect(find.text('Member'), findsNothing);
        await tester.ensureVisible(find.text(name));
        await tester.tap(find.text(name));
        expect(opened, 8);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      expect(requests, 1);
    },
  );

  testWidgets('library summary works for an unlinked MP3 without a release', (
    tester,
  ) async {
    final previous = languageNotifier.value;
    addTearDown(() => languageNotifier.value = previous);
    languageNotifier.value = 'ru';
    final song = LocalMusicEntry(
      id: -1,
      digest: 'f' * 64,
      title: 'Local recording',
      artist: 'Local artist',
    ).toTrack(unknownAlbum: tr('local_import_unknown_album'));
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response('', 503);
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      screen(
        artistId: (song['album'] as Map)['artist']['id'] as int,
        client: client,
        getTracks: () => [song],
      ),
    );
    expect(find.text('Из медиатеки: 1 трек'), findsOneWidget);
    expect(find.text(tr('artist_bio')), findsNothing);
    expect(requests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fresh metadata appears without waiting for the artist photo', (
    tester,
  ) async {
    largeViewport(tester);
    final cache = File('${directory.path}/artist_details_7.json');
    cache.writeAsStringSync(jsonEncode({'id': 7, 'bio': 'Old biography'}));
    final fresh = {
      'id': 7,
      'name': 'Artist',
      'bio': 'Fresh biography',
      'photo': 'http://localhost/artists/new.jpg',
      'albums': [],
      'tracks': [],
    };
    final photoRequested = Completer<void>();
    final photoResponse = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.path.contains('/artists/new.jpg')) {
        photoRequested.complete();
        return photoResponse.future;
      }
      return http.Response(jsonEncode(fresh), 200);
    });

    addTearDown(client.close);
    // Seed the image cache: HTTP metadata is mocked separately from NetworkImage.
    final frame = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
        File('${directory.path}/cover_1001.jpg').readAsBytesSync(),
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame;
    });
    PaintingBinding.instance.imageCache.putIfAbsent(
      const NetworkImage('http://localhost/artists/new.jpg'),
      () => OneFrameImageStreamCompleter(
        Future.value(ImageInfo(image: frame!.image)),
      ),
    );
    addTearDown(PaintingBinding.instance.imageCache.clear);
    await tester.pumpWidget(screen(client: client, getTracks: () => []));
    await driveUntil(tester, photoRequested);
    await tester.pump();
    expect(find.text('Fresh biography'), findsOneWidget);
    expect(find.text('Old biography'), findsNothing);
    expect(photoResponse.isCompleted, isFalse);
    expect(jsonDecode(cache.readAsStringSync()), fresh);

    await tester.pumpWidget(const SizedBox.shrink());
    photoResponse.complete(http.Response('', 503));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fresh catalog replaces server snapshots and matches artist IDs only',
    (tester) async {
      largeViewport(tester);
      final requested = Completer<void>();
      final oldTrack = track(1001, 'Old snapshot song');
      final client = MockClient((_) async {
        if (!requested.isCompleted) requested.complete();
        return http.Response(
          jsonEncode({
            'id': 7,
            'name': 'Old name',
            'bio': 'Biography stays',
            'tracks': [oldTrack],
            'albums': [oldTrack['album']],
          }),
          200,
        );
      });
      addTearDown(client.close);
      var tracks = <dynamic>[track(1002, 'Fresh catalog song')];
      (tracks.first['album']['artist'] as Map)['name'] = 'Renamed artist';
      final unrelated = track(1003, 'Artist tribute song');
      (unrelated['album']['artist'] as Map)['id'] = 70;
      (unrelated['album']['artist'] as Map)['name'] = 'Artist tribute';
      tracks.add(unrelated);
      await tester.pumpWidget(screen(client: client, getTracks: () => tracks));
      await driveUntil(tester, requested);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.text('Fresh catalog song'), findsOneWidget);
      expect(find.text('Old snapshot song'), findsNothing);
      expect(find.text('Artist tribute song'), findsNothing);
      expect(find.text('Renamed artist'), findsOneWidget);
      expect(find.text('Biography stays'), findsOneWidget);

      tracks = [unrelated];
      libraryChanges.notifyListeners();
      await tester.pump();
      expect(find.text('Fresh catalog song'), findsNothing);
      expect(find.text('Old snapshot song'), findsNothing);
      expect(find.text('Biography stays'), findsOneWidget);
      await settleImages(tester);
      final state = tester.state(find.byType(ArtistScreen)) as dynamic;
      final metadataIdle = Completer<void>();
      unawaited(
        (state.metadataIdle as Future<void>).then(
          (_) => metadataIdle.complete(),
        ),
      );
      await driveUntil(tester, metadataIdle);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  for (final artistId in [7, 8]) {
    testWidgets(
      'one release, separate singles and shared credits for artist $artistId',
      (tester) async {
        largeViewport(tester);
        final requested = Completer<void>();
        final client = MockClient((_) async {
          requested.complete();
          return http.Response('', 503);
        });
        addTearDown(client.close);
        final songs = albumTracks(5);
        for (final song in songs) {
          song['album']['cover'] = 'http://localhost/shared.jpg';
          song['artists'] = [
            {'id': 8, 'name': 'Guest'},
          ];
        }
        songs[0]['album']['catalog_ids'] = {'itunes': '111'};
        (songs[0]['album'] as Map).remove('cover');
        songs[0]['track_number'] = 2;
        songs[1]['album']['catalog_ids'] = {'itunes': 111};
        songs[1]['track_number'] = 1;
        songs[1]['artists'] = [];
        songs[2]['album']['catalog_ids'] = {'itunes': '222'};
        songs[2]['album']['title'] = 'Album 1';
        songs[3]['album']['title'] = 'Other single';
        songs[4]['album']['title'] = 'Other single - Single';
        List<dynamic>? downloaded, played;
        await tester.pumpWidget(
          screen(
            artistId: artistId,
            client: client,
            getTracks: () => songs,
            onDownloadAlbum: (tracks) async => downloaded = tracks,
            onPlayTrack: (tracks, _) => played = tracks,
          ),
        );
        await driveUntil(tester, requested);
        await tester.pump();
        Finder card(int id) => find.byKey(ValueKey('artist_album_$id'));
        expect(card(2001), findsNothing);
        for (final id in [2000, 2002, 2003, 2004]) {
          expect(card(id), findsOneWidget);
        }
        expect(
          find.descendant(of: card(2000), matching: find.byIcon(Icons.album)),
          findsNothing,
        );
        await tester.tap(card(2000));
        await tester.pump();
        expect(find.text('Track 3'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('artist_track_2000')));
        expect(
          played!.map((t) => t['id']),
          artistId == 7 ? [2001, 2000] : [2000],
        );
        await tester.tap(
          find.byKey(const ValueKey('download_artist_selection')),
        );
        expect(downloaded!.map((t) => t['id']), [2001, 2000]);
        expect(songs[1]['album']['id'], 2001);
        await settleImages(tester);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('a selected album follows a confirmed merge on refresh', (
    tester,
  ) async {
    largeViewport(tester);
    final client = MockClient((_) async => http.Response('', 503));
    addTearDown(client.close);
    final songs = albumTracks(3);
    songs[0]['album']['catalog_ids'] = {'deezer': 44};
    await tester.pumpWidget(screen(client: client, getTracks: () => songs));
    final state = tester.state(find.byType(ArtistScreen)) as dynamic;
    final idle = Completer<void>();
    unawaited(
      (state.metadataIdle as Future<void>).then((_) => idle.complete()),
    );
    await driveUntil(tester, idle);
    await tester.pump();
    final oldCard = find.byKey(const ValueKey('artist_album_2001'));
    await tester.tap(oldCard);
    await tester.pump();
    expect(find.text('Track 1'), findsNothing);
    songs[1]['album']['catalog_ids'] = {'deezer': 44};
    songs.add(songs[0]);
    libraryChanges.notifyListeners();
    await tester.pump();
    expect(oldCard, findsNothing);
    expect(find.text('Track 1'), findsOneWidget);
    expect(find.text('Track 2'), findsOneWidget);
    expect(find.text('Track 3'), findsNothing);
    await settleImages(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('artist selection download receives current album tracks', (
    tester,
  ) async {
    largeViewport(tester);
    final requested = Completer<void>();
    final client = MockClient((_) async {
      requested.complete();
      return http.Response('', 503);
    });
    addTearDown(client.close);
    final first = track(1001, 'First album song');
    final second = track(1002, 'Second album song');
    (second['album'] as Map)['id'] = 20;
    (second['album'] as Map)['title'] = 'Other album';
    List<dynamic>? downloaded;
    await tester.pumpWidget(
      screen(
        client: client,
        getTracks: () => [first, second],
        onDownloadAlbum: (tracks) async {
          downloaded = tracks;
        },
      ),
    );
    await driveUntil(tester, requested);
    await tester.pump();
    await tester.tap(find.text('Other album').first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('download_artist_selection')));
    await tester.pump();
    expect(downloaded!.map((track) => track['id']), [1002]);
    await settleImages(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late server response is ignored after leaving the screen', (
    tester,
  ) async {
    final requested = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((_) {
      requested.complete();
      return response.future;
    });

    addTearDown(client.close);
    await tester.pumpWidget(screen(client: client, getTracks: () => []));
    await driveUntil(tester, requested);
    await tester.pumpWidget(const SizedBox.shrink());
    response.complete(http.Response('{"id":7,"bio":"Late"}', 200));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    libraryChanges.notifyListeners();
    activeTrackNotifier.value = {'id': 1001};
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      File('${directory.path}/artist_details_7.json').existsSync(),
      isFalse,
    );
  });

  testWidgets(
    'featured artist album download includes other performers songs',
    (tester) async {
      largeViewport(tester);
      final requested = Completer<void>();
      final client = MockClient((_) async {
        if (!requested.isCompleted) requested.complete();
        return http.Response('', 503);
      });
      addTearDown(client.close);
      final collaboration = track(1001, 'Collaboration');
      (collaboration['album']['artist'] as Map)['id'] = 70;
      collaboration['artists'] = [
        {'id': 7, 'name': 'Artist'},
      ];
      final solo = track(1002, 'Other performer solo');
      (solo['album']['artist'] as Map)['id'] = 70;
      List<dynamic>? downloaded;
      await tester.pumpWidget(
        screen(
          client: client,
          getTracks: () => [collaboration, solo],
          onDownloadAlbum: (tracks) async => downloaded = tracks,
        ),
      );
      await driveUntil(tester, requested);
      await tester.pump();
      await tester.tap(find.text('Album').first);
      await tester.pump();
      expect(find.text('Other performer solo'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('download_artist_selection')));
      await tester.pump();
      expect(downloaded!.map((track) => track['id']), [1001, 1002]);
      await settleImages(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'late artist GET cannot replace newer live metadata or disk snapshot',
    (tester) async {
      largeViewport(tester);
      final requested = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((_) {
        if (!requested.isCompleted) requested.complete();
        return response.future;
      });
      addTearDown(client.close);
      final snapshot = File('${directory.path}/artist_details_7.json');
      await tester.runAsync(
        () => snapshot.writeAsString(
          jsonEncode({'id': 7, 'name': 'Artist', 'bio': 'Initial bio'}),
        ),
      );
      await tester.pumpWidget(
        screen(client: client, getTracks: () => [track(1001, 'Song')]),
      );
      await driveUntil(tester, requested);
      await tester.runAsync(
        () => snapshot.writeAsString(
          jsonEncode({'id': 7, 'name': 'Artist', 'bio': 'Fresh manual bio'}),
        ),
      );
      libraryChanges.notifyListeners();
      final state = tester.state(find.byType(ArtistScreen)) as dynamic;
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(find.text('Fresh manual bio'), findsOneWidget);
      response.complete(
        http.Response(
          jsonEncode({
            'id': 7,
            'name': 'Old name',
            'bio': 'Stale response',
            'tracks': [],
            'albums': [],
          }),
          200,
        ),
      );
      final idle = Completer<void>();
      unawaited(
        (state.metadataIdle as Future<void>).then((_) => idle.complete()),
      );
      await driveUntil(tester, idle);
      expect(find.text('Fresh manual bio'), findsOneWidget);
      expect(find.text('Stale response'), findsNothing);
      final saved = await tester.runAsync(() => snapshot.readAsString());
      expect(jsonDecode(saved!)['bio'], 'Fresh manual bio');
      await settleImages(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an album with no optional cover keeps its fallback icon', (
    tester,
  ) async {
    largeViewport(tester);
    final requested = Completer<void>();
    final client = MockClient((_) async {
      requested.complete();
      return http.Response('', 503);
    });
    addTearDown(client.close);
    final song = track(1003, 'No artwork song');
    (song['album'] as Map)['cover'] = null;
    await tester.pumpWidget(screen(client: client, getTracks: () => [song]));
    await driveUntil(tester, requested);
    await settleImages(tester);
    expect(find.text('No artwork song'), findsOneWidget);
    expect(find.byIcon(Icons.album), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'selected album remains downloadable from initial detail fallback',
    (tester) async {
      largeViewport(tester);
      final requested = Completer<void>();
      final first = track(1001, 'Fallback collaboration');
      (first['album']['artist'] as Map)['id'] = 70;
      first['artists'] = [
        {'id': 7, 'name': 'Artist'},
      ];
      final second = track(1002, 'Fallback solo');
      (second['album']['artist'] as Map)['id'] = 70;
      final client = MockClient((_) async {
        if (!requested.isCompleted) requested.complete();
        return http.Response(
          jsonEncode({
            'id': 7,
            'name': 'Artist',
            'tracks': [first],
            'albums': [
              {
                ...first['album'] as Map,
                'tracks': [first, second],
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      List<dynamic>? downloaded;
      await tester.pumpWidget(
        screen(
          client: client,
          getTracks: () => [],
          onDownloadAlbum: (tracks) async => downloaded = tracks,
        ),
      );
      await driveUntil(tester, requested);
      final state = tester.state(find.byType(ArtistScreen)) as dynamic;
      final idle = Completer<void>();
      unawaited(
        (state.metadataIdle as Future<void>).then((_) => idle.complete()),
      );
      await driveUntil(tester, idle);
      await tester.tap(find.text('Album').first);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('download_artist_selection')));
      await tester.pump();
      expect(downloaded!.map((track) => track['id']), [1001, 1002]);
      libraryChanges.notifyListeners();
      await tester.pump();
      expect(find.text('Fallback collaboration'), findsNothing);
      final latestIdle = Completer<void>();
      unawaited(
        (state.metadataIdle as Future<void>).then((_) => latestIdle.complete()),
      );
      await driveUntil(tester, latestIdle);
      await settleImages(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final width in [375.0, 1440.0]) {
    testWidgets(
      'artist layout keeps background and cached biography at width $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final background = img.Image(width: 32, height: 32)
          ..clear(img.ColorRgb8(60, 78, 98));
        File(
          '${directory.path}/background.png',
        ).writeAsBytesSync(img.encodePng(background));
        customBackgroundNotifier.value = 'background.png';
        final biography =
            'Биография из локального каталога. '
            'Исполнитель, альбомы и совместные записи доступны без подключения к серверу. '
            'Музыка и сохранённые данные остаются на устройстве.';
        File(
          '${directory.path}/artist_details_7.json',
        ).writeAsStringSync(jsonEncode({'id': 7, 'bio': 'Stale detail cache'}));
        final requested = Completer<void>();
        final client = MockClient((_) async {
          requested.complete();
          return http.Response('', 503);
        });
        addTearDown(client.close);
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('artist_preview'),
            child: screen(
              client: client,
              getTracks: () => [
                track(1001, 'Трек из библиотеки')
                  ..['artists'] = [
                    {'id': 8, 'name': 'Автостопом по фазе сна'},
                  ],
              ],
              onOpenArtist: (id, _) => expect(id, 8),
              initialArtistData: {
                'id': 7,
                'name': 'Кишлак',
                'bio': biography,
                'relations': [
                  {
                    'id': 8,
                    'name': 'Автостопом по фазе сна',
                    'kind': 'same_person',
                  },
                ],
              },
            ),
          ),
        );
        expect(find.text(biography), findsOneWidget);
        await driveUntil(tester, requested);
        await settleImages(tester);
        await tester.pumpAndSettle();
        expect(find.text(biography), findsOneWidget);
        expect(find.text('Stale detail cache'), findsNothing);
        expect(find.byKey(const ValueKey('artist_background')), findsOneWidget);
        final portrait = tester.widget<Container>(
          find.byKey(const ValueKey('artist_portrait')),
        );
        final decoration = portrait.decoration! as BoxDecoration;
        expect(decoration.boxShadow, isNull);
        expect(decoration.gradient, isNull);
        expect(
          tester.getSize(find.text(biography)).width,
          lessThanOrEqualTo(780),
        );
        expect(tester.takeException(), isNull);
        await saveArtistPreview(tester, 'artist_${width.toInt()}');
        expect(
          find.widgetWithText(TextButton, 'Автостопом по фазе сна'),
          findsOneWidget,
        );
        if (width == 375) {
          final expand = find.byKey(const ValueKey('artist_bio_expand'));
          expect(expand, findsOneWidget);
          await tester.tap(expand);
          await tester.pump();
          expect(tester.widget<Text>(find.text(biography)).maxLines, isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

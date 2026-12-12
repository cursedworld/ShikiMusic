import 'dart:ui' show ImageByteFormat, PointerDeviceKind;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/downloaded_only.dart';
import 'package:shiki/globals.dart';
import 'package:shiki/localization.dart';
import 'package:shiki/screens/artist_screen.dart';
import 'package:shiki/screens/home_screen.dart';

class _PlayerState extends MainAppScreenState {
  late BuildContext testContext;
  int lyricsOpened = 0;

  @override
  BuildContext get context => testContext;

  @override
  void showLyricsScreen() => lyricsOpened++;
}

const _track = {
  'id': 1,
  'title': 'Current track',
  'artists': [
    {'id': 27, 'name': 'Solo artist'},
  ],
};
const _position = Duration(seconds: 42);
const _duration = Duration(minutes: 3);
const _desktopPanel = ValueKey('desktop_player');

Future<_PlayerState> _openPlayer(
  WidgetTester tester, {
  bool mobile = false,
  Map<String, dynamic> track = _track,
}) async {
  final previousMode = downloadedOnly.value;
  final previousPath = globalLocalPath;
  downloadedOnly.value = true;
  globalLocalPath = '';
  addTearDown(() {
    downloadedOnly.value = previousMode;
    globalLocalPath = previousPath;
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = mobile
      ? const Size(320, 800)
      : const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final state = _PlayerState()
    ..playingQueue = [
      track,
      {..._track, 'id': 2, 'title': 'Next track'},
    ]
    ..playingPlaylistId = 16
    ..isPlaying = true;
  state.currentPositionNotifier.value = _position;
  state.fullDurationNotifier.value = _duration;
  addTearDown(() {
    state.catalogSyncStatus.dispose();
    state.searchInput.dispose();
    state.searchFocusNode.dispose();
    state.currentPositionNotifier.dispose();
    state.fullDurationNotifier.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (context) {
          state.testContext = context;
          return Scaffold(
            bottomNavigationBar: mobile ? state.buildMobileMiniPlayer() : null,
            body: mobile
                ? null
                : Row(
                    children: [
                      const Spacer(),
                      RepaintBoundary(
                        key: _desktopPanel,
                        child: state.buildDesktopPlayer(context),
                      ),
                    ],
                  ),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<Digest?> _desktopPanelPixels(WidgetTester tester) => tester.runAsync(
  () async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_desktopPanel),
    );
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      return sha256.convert(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  },
);

void main() {
  testWidgets(
    'project links reuse the previous page and preserve playback offline',
    (tester) async {
      final state = await _openPlayer(tester);
      const names = {27: 'Solo artist', 28: 'Side project'};
      state.cachedArtists = [
        for (final id in names.keys)
          {
            'id': id,
            'name': names[id],
            'bio': 'Bio $id',
            'relations': [
              for (final target in names.keys.where((other) => other != id))
                {'id': target, 'name': names[target], 'kind': 'same_person'},
              {'id': 29, 'name': 'Missing', 'kind': 'same_person'},
              {'id': 28, 'name': 'Group', 'kind': 'member_of'},
            ],
          },
      ];
      state.cachedTracks = [
        for (final id in names.keys)
          {
            'id': id,
            'title': 'Song $id',
            'duration': 120,
            'album': {
              'id': id,
              'title': 'Album $id',
              'artist': {'id': id, 'name': names[id]},
            },
          },
      ];
      await tester.tap(find.text('Solo artist'));
      await tester.pumpAndSettle();
      final original = tester.state(find.byType(ArtistScreen));
      await tester.tap(find.byKey(const ValueKey('artist_album_27')));
      await tester.pumpAndSettle();
      expect(find.text("${tr('albums_title')}: Album 27"), findsOneWidget);
      expect(find.text('Group'), findsNothing);
      await tester.tap(find.text('Missing'));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(ArtistScreen)), same(original));
      await tester.tap(find.text('Side project'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ArtistScreen>(find.byType(ArtistScreen)).artistId,
        28,
      );
      expect(find.text('Song 28'), findsOneWidget);
      expect(find.text('Song 27'), findsNothing);
      await tester.tap(find.text('Solo artist'));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(ArtistScreen)), same(original));
      expect(state.playingTrack, same(_track));
      expect(find.text("${tr('albums_title')}: Album 27"), findsOneWidget);
      expect(state.playingQueue.map((track) => track['id']), [1, 2]);
      expect(state.isPlaying, isTrue);
      expect(state.currentPositionNotifier.value, _position);
    },
  );

  testWidgets(
    'clicking the artist opens their page without changing playback',
    (tester) async {
      final state = await _openPlayer(tester);

      final artist = find.text('Solo artist');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(4, 4));
      addTearDown(mouse.removePointer);
      final beforeHover = await _desktopPanelPixels(tester);
      expect(beforeHover, isNotNull);
      await mouse.moveTo(tester.getCenter(artist));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(await _desktopPanelPixels(tester), beforeHover);
      expect(find.text(tr('artist_open_page')), findsNothing);
      expect(
        tester.widget<Text>(artist).style?.decoration,
        isNot(TextDecoration.underline),
      );

      await tester.tap(artist);
      await tester.pumpAndSettle();

      expect(find.byType(ArtistScreen), findsOneWidget);
      expect(
        tester.widget<ArtistScreen>(find.byType(ArtistScreen)).artistId,
        27,
      );
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.text('Current track'), findsOneWidget);
      expect(state.playingTrack, same(_track));
      expect(state.playingQueue.map((track) => track['id']), [1, 2]);
      expect(state.playingPlaylistId, 16);
      expect(state.isPlaying, isTrue);
      expect(state.currentPositionNotifier.value, _position);
      expect(state.fullDurationNotifier.value, _duration);
    },
  );

  testWidgets('each desktop credit opens its own page without a menu', (
    tester,
  ) async {
    const lead = {'id': 45, 'name': 'Lead, Jr.'};
    await _openPlayer(
      tester,
      track: {
        ..._track,
        'album': {'artist': lead},
        'artists': [
          lead,
          {'id': 76, 'name': 'Guest'},
          {'name': 'Unlisted'},
        ],
      },
    );

    expect(find.text('Lead, Jr.'), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      findsNothing,
    );
    await tester.tap(find.text('Unlisted'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtistScreen), findsNothing);

    for (final (name, id) in [('Guest', 76), ('Lead, Jr.', 45)]) {
      await tester.tap(find.text(name), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ArtistScreen>(find.byType(ArtistScreen)).artistId,
        id,
      );
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('long desktop credits stay separately reachable by keyboard', (
    tester,
  ) async {
    const first = 'An unusually long lead artist name';
    const second = 'Another unusually long guest name';
    await _openPlayer(
      tester,
      track: {
        ..._track,
        'artists': [
          {'id': 45, 'name': first},
          {'id': 76, 'name': second},
        ],
      },
    );

    expect(
      tester.getTopLeft(find.text(first)).dy,
      lessThan(tester.getTopLeft(find.text(second)).dy),
    );
    expect(tester.takeException(), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(tester.widget<ArtistScreen>(find.byType(ArtistScreen)).artistId, 76);
  });

  testWidgets('the artist link is reachable and opens with the keyboard', (
    tester,
  ) async {
    await _openPlayer(
      tester,
      track: {
        ..._track,
        'artists': [
          {'id': -10, 'name': 'Local artist'},
        ],
      },
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(
      tester.widget<ArtistScreen>(find.byType(ArtistScreen)).artistId,
      -10,
    );
  });

  testWidgets(
    'mini-player can open a guest artist and the title opens lyrics',
    (tester) async {
      final state = await _openPlayer(
        tester,
        mobile: true,
        track: {
          ..._track,
          'album': {
            'artist': {'id': 45, 'name': 'Lead artist'},
          },
          'artists': [
            {'id': 45, 'name': 'Lead artist'},
            {'id': 76, 'name': 'Guest artist'},
          ],
        },
      );
      await tester.tap(find.text('Current track'));
      expect(state.lyricsOpened, 1);
      expect(find.byTooltip(tr('artist_choose')), findsNothing);

      await tester.tap(find.text('Lead artist, Guest artist'));
      await tester.pumpAndSettle();
      expect(find.text('Lead artist'), findsOneWidget);
      expect(state.lyricsOpened, 1);
      await tester.tap(find.text('Guest artist'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<ArtistScreen>(find.byType(ArtistScreen)).artistId,
        76,
      );
    },
  );

  testWidgets('a name without an artist ID stays plain text', (tester) async {
    await _openPlayer(
      tester,
      track: {
        ..._track,
        'artists': [
          {'name': 'Name without a page'},
        ],
      },
    );

    await tester.tap(find.text('Name without a page'));
    await tester.pumpAndSettle();

    expect(find.byType(ArtistScreen), findsNothing);
  });
}

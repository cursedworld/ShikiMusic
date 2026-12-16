import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/downloaded_only.dart';
import 'package:shiki/globals.dart';
import 'package:shiki/music_spectrum.dart' show musicSpectrumBandCount;
import 'package:shiki/screens/home_screen.dart';
import 'package:shiki/widgets/music_visualizer.dart';

const _windows = TargetPlatformVariant({TargetPlatform.windows});
const _surface = ValueKey('home_spectrum_paint');
const _capabilities = MethodChannel('shiki/music_spectrum_capabilities');
const _frames = MethodChannel('shiki/music_spectrum');
const _preview = String.fromEnvironment('SHIKI_SPECTRUM_PREVIEW');
const _font = String.fromEnvironment('SHIKI_TEST_FONT');
const _icons = String.fromEnvironment('SHIKI_TEST_ICONS');

class _HomeFixture extends MainAppScreenState {
  int? tappedTrack;

  @override
  void startPlayback(List<dynamic> targetQueue, int index, {int? playlistId}) {
    tappedTrack = targetQueue[index]['id'] as int;
  }
}

void _mockCapture(WidgetTester tester, List<String> calls) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_capabilities, (message) async {
    expect(message.method, 'available');
    return true;
  });
  messenger.setMockMethodCallHandler(_frames, (message) async {
    calls.add(message.method);
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(_capabilities, null);
    messenger.setMockMethodCallHandler(_frames, null);
  });
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  addTearDown(
    () => tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    ),
  );
}

Future<void> _frame(WidgetTester tester, Float32List values) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _frames.name,
      const StandardMethodCodec().encodeSuccessEnvelope(values),
      (_) {},
    );

Future<ByteData?> _pixels(WidgetTester tester, {bool savePreview = false}) =>
    tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_surface),
      );
      final image = await boundary.toImage();
      try {
        if (savePreview && _preview.isNotEmpty) {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(_preview).writeAsBytes(png!.buffer.asUint8List());
        }
        return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      } finally {
        image.dispose();
      }
    });

void main() {
  setUpAll(() async {
    if (_preview.isEmpty) return;
    for (final (name, path) in [
      ('SpectrumFixture', _font),
      ('MaterialIcons', _icons),
    ]) {
      if (path.isEmpty) continue;
      final loader = FontLoader(name)
        ..addFont(File(path).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  testWidgets('capture runs only while enabled, playing and on screen', (
    tester,
  ) async {
    final enabled = ValueNotifier(false);
    final playing = ValueNotifier(true);
    final reducedMotion = ValueNotifier(false);
    addTearDown(enabled.dispose);
    addTearDown(playing.dispose);
    addTearDown(reducedMotion.dispose);

    final calls = <String>[];
    _mockCapture(tester, calls);

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: reducedMotion,
          builder: (context, reduced, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              MusicVisualizer(enabled: enabled, playing: playing),
              Align(
                child: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => unawaited(
                      Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              const Scaffold(body: Text('Another page')),
                        ),
                      ),
                    ),
                    child: const Text('Open page'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(calls, isEmpty);

    enabled.value = true;
    await tester.pumpAndSettle();
    expect(calls, ['listen']);
    playing.value = false;
    await tester.pumpAndSettle();
    expect(calls.last, 'cancel');
    playing.value = true;
    await tester.pumpAndSettle();
    expect(calls.last, 'listen');

    await tester.tap(find.text('Open page'));
    await tester.pumpAndSettle();
    expect(calls.last, 'cancel');
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(calls.last, 'listen');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(calls.last, 'cancel');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls.last, 'listen');

    reducedMotion.value = true;
    await tester.pumpAndSettle();
    expect(calls.last, 'cancel');
    reducedMotion.value = false;
    await tester.pumpAndSettle();
    expect(calls.last, 'listen');
    enabled.value = false;
    await tester.pumpAndSettle();
    expect(calls.last, 'cancel');
    expect(calls.length, 10);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: _windows);

  for (final (width, maxGap) in [(360, 4), (1280, 6)]) {
    testWidgets('spectrum bars have small visible gaps at $width px', (
      tester,
    ) async {
      const height = 240;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final enabled = ValueNotifier(true);
      final playing = ValueNotifier(true);
      addTearDown(enabled.dispose);
      addTearDown(playing.dispose);
      _mockCapture(tester, []);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox.expand(
              child: RepaintBoundary(
                key: _surface,
                child: MusicVisualizer(enabled: enabled, playing: playing),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Float32List levels() =>
          Float32List(musicSpectrumBandCount)
            ..fillRange(0, musicSpectrumBandCount, .85);
      await _frame(tester, levels());
      await tester.pump();

      final pixels = (await _pixels(tester))!;
      final surface = find.descendant(
        of: find.byType(MusicVisualizer),
        matching: find.byType(RepaintBoundary),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(surface);
      int paints() =>
          boundary.debugAsymmetricPaintCount +
          boundary.debugSymmetricPaintCount;
      final count = paints();
      for (var i = 0; i < 30; i++) {
        await _frame(tester, levels());
        await tester.pump();
      }
      expect(paints(), count);
      await _frame(tester, levels()..[0] = 1);
      await tester.pump();
      expect(paints(), count + 1);
      await _frame(tester, Float32List(musicSpectrumBandCount));
      await tester.pump();
      await _frame(tester, levels()..fillRange(0, musicSpectrumBandCount, .01));
      await tester.pump();
      expect(paints(), count + 2);
      await tester.pumpWidget(const SizedBox.shrink());
      // Read alpha across a row above the rounded ends of the bars.
      final row = (height - 14) * width * 4;
      final gaps = <int>[];
      var lastPainted = -1;
      for (var x = 0; x < width; x++) {
        if (pixels.getUint8(row + 4 * x + 3) < 40) continue;
        if (lastPainted >= 0 && x > lastPainted + 1) {
          gaps.add(x - lastPainted - 1);
        }
        lastPainted = x;
      }
      expect(gaps, hasLength(musicSpectrumBandCount - 1));
      expect(gaps, everyElement(inInclusiveRange(1, maxGap)));
    }, variant: _windows);
  }

  testWidgets('bands stay behind the track list and disappear off Home', (
    tester,
  ) async {
    const width = 1280;
    const accent = Color(0xff18ffff);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(width * 1.0, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final original = (
      musicVisualizerEnabledNotifier.value,
      isPlayingNotifier.value,
      customBackgroundNotifier.value,
      downloadedOnly.value,
      languageNotifier.value,
      accentColorNotifier.value,
    );
    musicVisualizerEnabledNotifier.value = true;
    isPlayingNotifier.value = true;
    customBackgroundNotifier.value = null;
    downloadedOnly.value = false;
    languageNotifier.value = 'ru';
    accentColorNotifier.value = accent;
    addTearDown(() {
      musicVisualizerEnabledNotifier.value = original.$1;
      isPlayingNotifier.value = original.$2;
      customBackgroundNotifier.value = original.$3;
      downloadedOnly.value = original.$4;
      languageNotifier.value = original.$5;
      accentColorNotifier.value = original.$6;
    });
    final calls = <String>[];
    _mockCapture(tester, calls);
    final tracks = [
      for (final (index, name) in [
        'Свет витрин',
        'Северный ветер',
        'Дальше от города',
        'Телефон молчит',
        'До первого снега',
        'Между домами',
        'Белый шум',
        'У последнего вагона',
      ].indexed)
        {
          'id': index + 1,
          'title': name,
          'artists': [
            {'id': 1, 'name': 'Тестовый исполнитель'},
          ],
        },
    ];
    final state = _HomeFixture()
      ..cachedTracks = tracks
      ..isLoading = false
      ..isPlaying = true
      ..playingQueue = [tracks.first];
    addTearDown(state.catalogSyncStatus.dispose);
    addTearDown(state.searchInput.dispose);
    addTearDown(state.searchFocusNode.dispose);
    addTearDown(state.currentPositionNotifier.dispose);
    addTearDown(state.fullDurationNotifier.dispose);
    late StateSetter rerender;
    final theme = ThemeData.dark();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(primary: accent),
          textTheme: theme.textTheme.apply(
            fontFamily: _font.isNotEmpty ? 'SpectrumFixture' : null,
          ),
        ),
        home: StatefulBuilder(
          builder: (context, setState) {
            rerender = setState;
            return RepaintBoundary(key: _surface, child: state.build(context));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, ['listen']);

    final layer = find.byType(MusicVisualizer);
    final bounds = tester.getRect(layer);
    final row = find.text('Белый шум');
    final rowBounds = tester.getRect(row);
    expect(rowBounds.top, greaterThan(bounds.bottom - 210));
    final sample =
        (bounds.bottom.toInt() - 14) * width + bounds.left.toInt() + 33;
    final before = (await _pixels(tester))!;
    await _frame(
      tester,
      Float32List.fromList([
        .88,
        .43,
        1,
        .73,
        .94,
        .35,
        .6,
        .83,
        .45,
        .75,
        .56,
        .26,
        .4,
        .19,
        .53,
        .66,
        .28,
        .48,
        .30,
        .2,
        .43,
        .3,
        .22,
        .1,
      ]),
    );
    await tester.pump();

    final after = (await _pixels(tester, savePreview: true))!;
    final paintArea = tester.getRect(
      find.descendant(of: layer, matching: find.byType(RepaintBoundary)),
    );
    expect(paintArea.bottomLeft, bounds.bottomLeft);
    expect(paintArea.width, lessThanOrEqualTo(246));
    expect(paintArea.height, lessThanOrEqualTo(214));
    expect(
      after.getUint8(4 * sample + 1),
      greaterThan(before.getUint8(4 * sample + 1) + 20),
    );
    expect(
      after.getUint32(4 * (sample - 220 * width)),
      before.getUint32(4 * (sample - 220 * width)),
    );
    expect(tester.getRect(row), rowBounds);
    await tester.tap(row);
    expect(state.tappedTrack, 7);

    rerender(() => state.navId = 1);
    await tester.pumpAndSettle();
    expect(layer, findsNothing);
    expect(calls, ['listen', 'cancel']);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: _windows);
}

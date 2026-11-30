import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/player_shortcuts.dart';
import 'package:shiki/widgets/clip_preview.dart';
import 'package:video_player/video_player.dart';

void main() {
  late int toggles;
  late KeyEventResult result;
  late OnKeyEventCallback handler;
  setUp(() {
    toggles = 0;
    result = KeyEventResult.ignored;
    handler = (event) =>
        result = handlePlaybackSpace(event, onToggle: () => toggles++);
    FocusManager.instance.addEarlyKeyEventHandler(handler);
  });
  tearDown(() => FocusManager.instance.removeEarlyKeyEventHandler(handler));

  testWidgets('space still toggles playback outside text input', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: Focus(autofocus: true, child: const SizedBox())),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    expect(result, KeyEventResult.handled);
    expect(toggles, 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    expect(toggles, 1);
  });

  testWidgets('space keeps the new track after dismissing an expanded clip', (
    tester,
  ) async {
    final controller = VideoPlayerController.asset('unused-test-clip.mp4')
      ..value = const VideoPlayerValue(
        duration: Duration(minutes: 2),
        isInitialized: true,
        size: Size(1280, 720),
      );
    final clip = ValueNotifier<VideoPlayerController?>(controller);
    addTearDown(controller.dispose);
    addTearDown(clip.dispose);
    var track = 1;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                ListTile(
                  title: const Text('Clip track'),
                  autofocus: true,
                  onTap: () => setState(() => track = 1),
                ),
                ListTile(
                  title: const Text('Next track'),
                  onTap: () => setState(() => track = 2),
                ),
                if (track == 1)
                  SizedBox.square(
                    dimension: 180,
                    child: ClipPreview(
                      controller: clip,
                      cover: const ColoredBox(color: Colors.black),
                      onExpanded: (_) {},
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ClipPreview), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();

    final frame = find.byKey(const ValueKey('expanded_clip_frame'));
    expect(frame, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(toggles, 0);
    final panel = tester.getRect(frame);
    await tester.tapAt(
      Offset(panel.right + 4, panel.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(frame, findsNothing);

    await tester.tap(find.text('Next track'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(track, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(track, 2);
    expect(toggles, 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(track, 2);
    expect(toggles, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(track, 1);
    expect(toggles, 2);
  });

  for (final field in ['playlist_name', 'search', 'server_address']) {
    testWidgets('space belongs to the $field text field, not playback', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextField(
              key: ValueKey(field),
              controller: controller,
              autofocus: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(ValueKey(field)),
        'Мой любимый плейлист',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      expect(result, KeyEventResult.ignored);
      expect(toggles, 0);
      expect(controller.text, 'Мой любимый плейлист');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('space activates a dialog button without pausing music', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                actions: [
                  TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(toggles, 0);
    expect(find.text('Close'), findsNothing);
  });

  testWidgets('space can activate an inline timing control without pausing', (
    tester,
  ) async {
    var adjustments = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaybackShortcutScope(
            child: TextButton(
              autofocus: true,
              onPressed: () => adjustments++,
              child: const Text('Earlier'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(adjustments, 1);
    expect(toggles, 0);
  });
}

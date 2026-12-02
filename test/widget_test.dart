import 'dart:io';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiki/globals.dart';
import 'package:shiki/localization.dart';
import 'package:shiki/main.dart';
import 'package:shiki/screens/settings_screen.dart';

void main() {
  testWidgets('App smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const MyApp());

    // Verify that the core screen renders without crashing.
    expect(find.byType(MaterialApp), findsOneWidget);
  });

  testWidgets('main tooltips can be hidden without hiding settings tooltips', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final originalPreference = hideTooltipsNotifier.value;
    hideTooltipsNotifier.value = false;
    addTearDown(() => hideTooltipsNotifier.value = originalPreference);
    Future<void> finishAnimation() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.pumpWidget(const MyApp());
    await finishAnimation();

    final settings = find.widgetWithIcon(IconButton, Icons.settings);
    final label = tr('settings');
    final tip = find.text(label, findRichText: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(settings));
    await finishAnimation();
    expect(tip, findsOneWidget);

    hideTooltipsNotifier.value = true;
    await finishAnimation();
    expect(tip, findsNothing);
    await mouse.moveTo(Offset.zero);
    await mouse.moveTo(tester.getCenter(settings));
    await finishAnimation();
    expect(tip, findsNothing);
    final settingsData = tester.getSemantics(settings).getSemanticsData();
    expect(settingsData.tooltip, label);
    expect(settingsData.hasAction(SemanticsAction.tap), isTrue);
    final artists = find.widgetWithIcon(IconButton, Icons.people_alt_outlined);
    expect(
      tester.getSemantics(artists).getSemanticsData().tooltip,
      tr('sidebar_artists'),
    );

    hideTooltipsNotifier.value = false;
    await finishAnimation();
    await mouse.moveTo(Offset.zero);
    await mouse.moveTo(tester.getCenter(settings));
    await finishAnimation();
    expect(tip, findsOneWidget);
    await mouse.removePointer();

    hideTooltipsNotifier.value = true;
    await finishAnimation();
    await tester.tap(settings);
    await finishAnimation();
    expect(find.byType(SettingsScreen), findsOneWidget);

    final originalBackground = customBackgroundNotifier.value;
    addTearDown(() => customBackgroundNotifier.value = originalBackground);
    customBackgroundNotifier.value = 'custom_bg_1.png';
    await finishAnimation();
    final removeBackground = find.byKey(
      const ValueKey('remove_custom_background'),
    );
    await mouse.addPointer(location: tester.getCenter(removeBackground));
    await finishAnimation();
    expect(
      find.text(tr('settings_remove_background'), findRichText: true),
      findsOneWidget,
    );
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  if (Platform.isWindows) {
    testWidgets('taskbar captions stay visible with main tooltips hidden', (
      tester,
    ) async {
      final originalPreference = hideTooltipsNotifier.value;
      hideTooltipsNotifier.value = true;
      addTearDown(() => hideTooltipsNotifier.value = originalPreference);
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      const taskbar = MethodChannel('shiki/taskbar_controls');
      final messenger = tester.binding.defaultBinaryMessenger;
      final updates = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(pathProvider, (_) async => null);
      messenger.setMockMethodCallHandler(taskbar, (call) async {
        if (call.method == 'update') {
          updates.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(pathProvider, null);
        messenger.setMockMethodCallHandler(taskbar, null);
      });

      await tester.pumpWidget(const MyApp());
      await tester.pump();
      final initial = updates.last;
      expect(initial['favoriteTip'], tr('taskbar_favorite_add'));
      expect(initial['previousTip'], tr('taskbar_previous'));
      expect(initial['playPauseTip'], tr('taskbar_play'));
      expect(initial['nextTip'], tr('taskbar_next'));
      final count = updates.length;
      hideTooltipsNotifier.value = false;
      await tester.pump();
      hideTooltipsNotifier.value = true;
      await tester.pump();
      expect(updates.length, count);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

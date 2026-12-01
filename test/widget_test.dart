import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/material.dart';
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

  testWidgets('tooltips can disappear while their controls stay accessible', (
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
  });
}

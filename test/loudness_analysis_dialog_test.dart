import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/local_loudness.dart';
import 'package:shiki/localization.dart';
import 'package:shiki/mp3_loudness_worker.dart';
import 'package:shiki/widgets/loudness_analysis_dialog.dart';

void main() {
  testWidgets('shows real progress and lets a narrow-screen user cancel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final result = Completer<LoudnessBatch>();
    LoudnessCancellation? token;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoudnessAnalysisDialog(
            count: 2,
            scan: (cancellation, progress) {
              token = cancellation;
              progress((completed: 0, current: .5, total: 2, saving: false));
              return result.future;
            },
          ),
        ),
      ),
    );
    expect(token, isNull);
    await tester.tap(find.text(tr('loudness_start')));
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .25,
    );
    await tester.tap(find.text(tr('cancel')));
    await tester.pump();
    expect(token?.cancelled, isTrue);
    result.complete((
      status: LoudnessStatus.cancelled,
      measured: 0,
      tagged: 0,
      cached: 0,
      failed: 0,
    ));
    await tester.pumpAndSettle();
    expect(find.text(tr('loudness_cancelled')), findsOneWidget);
    expect(find.text(tr('close')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

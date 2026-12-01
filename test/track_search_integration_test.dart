import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiki/downloaded_only.dart';
import 'package:shiki/globals.dart';
import 'package:shiki/localization.dart';
import 'package:shiki/screens/home_screen.dart';

class _SearchScreen extends MainAppScreen {
  const _SearchScreen();

  @override
  MainAppScreenState createState() => _SearchState();
}

class _SearchState extends MainAppScreenState {
  int syncs = 0;

  @override
  Future<void> startData() async => isLoading = false;

  @override
  Future<void> syncDatabase({
    bool reportFailure = false,
    bool refreshArtists = true,
  }) async => syncs++;

  @override
  void updateRPC({bool force = false}) {}
}

const _searchPath = '/api/tracks/search/';
const _importPath = '/api/smart_search/';
const _results = {
  'results': [
    {
      'video_id': 'official001',
      'title': 'Song [Official Audio]',
      'channel': 'Artist - Topic',
      'duration_seconds': 188,
    },
    {
      'video_id': 'original002',
      'title': 'Song [Original version]',
      'channel': 'Music archive',
      'duration_seconds': 185,
      'source_url': 'https://invalid.example/this-field-is-ignored',
    },
  ],
};

void main() {
  Future<void> withScreen(
    WidgetTester tester,
    Future<void> Function(_SearchState state) run,
    Future<http.Response> Function(http.Request request) handle, {
    String language = 'ru',
    double scale = 1,
  }) async {
    final previousMode = downloadedOnly.value;
    final previousLanguage = languageNotifier.value;
    downloadedOnly.value = false;
    languageNotifier.value = language;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(() {
      downloadedOnly.value = previousMode;
      languageNotifier.value = previousLanguage;
    });
    await http.runWithClient(() async {
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const _SearchScreen(),
          ),
        );
        await tester.pump();
        await run(tester.state<_SearchState>(find.byType(_SearchScreen)));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }, () => MockClient(handle));
  }

  Future<void> submit(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  testWidgets('a text search adds only the version the user selects', (
    tester,
  ) async {
    final imports = <String>[];
    final searches = <String>[];
    await withScreen(
      tester,
      (state) async {
        await submit(tester, 'Song Artist');
        expect(find.text(tr('search_youtube_results')), findsOneWidget);
        expect(find.text('Artist - Topic · 3:08'), findsOneWidget);
        expect(imports, isEmpty);
        await tester.tap(find.text(tr('cancel')));
        await tester.pumpAndSettle();
        expect(imports, isEmpty);

        await submit(tester, 'Song Artist');
        final original = find.text('Song [Original version]');
        await tester.ensureVisible(original);
        await tester.pumpAndSettle();
        await tester.tap(original);
        await tester.pumpAndSettle();
        expect(searches, ['Song Artist', 'Song Artist']);
        expect(imports, ['https://www.youtube.com/watch?v=original002']);
        expect(state.syncs, 1);
        expect(tester.takeException(), isNull);
      },
      (request) async {
        if (request.url.path == _searchPath) {
          expect(request.method, 'GET');
          searches.add(request.url.queryParameters['q']!);
          return http.Response(jsonEncode(_results), 200);
        }
        expect(request.url.path, _importPath);
        expect(request.method, 'POST');
        imports.add((jsonDecode(request.body) as Map)['source_url'] as String);
        return http.Response('{"status":"success","track_id":40}', 200);
      },
      scale: 2,
    );
  });

  testWidgets('a pasted video link still bypasses the text search', (
    tester,
  ) async {
    const link = 'https://youtu.be/official001';
    await withScreen(
      tester,
      (state) async {
        await submit(tester, link);
        expect(state.syncs, 1);
        expect(find.text(tr('search_youtube_results')), findsNothing);
      },
      (request) async {
        expect(request.method, 'GET');
        expect(request.url.path, _importPath);
        expect(request.url.queryParameters['q'], link);
        return http.Response('{"status":"success","track_id":40}', 200);
      },
    );
  });

  for (final (status, body, key) in [
    (200, '{"results":[]}', 'search_youtube_empty'),
    (404, '<html>Not a supported route</html>', 'search_youtube_update_server'),
    (502, '{"error":"raw diagnostics"}', 'search_youtube_unavailable'),
  ]) {
    testWidgets('text search handles HTTP $status without an import', (
      tester,
    ) async {
      await withScreen(
        tester,
        (state) async {
          await submit(tester, 'Unknown song');
          expect(find.text(tr(key)), findsOneWidget);
          expect(find.textContaining('raw diagnostics'), findsNothing);
          expect(state.syncs, 0);
        },
        (request) async {
          expect(request.url.path, _searchPath);
          return http.Response(body, status);
        },
      );
    });
  }

  testWidgets('an old result cannot interrupt a new search query', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    await withScreen(
      tester,
      (state) async {
        await tester.enterText(find.byType(TextField), 'Old query');
        final search = state.downloadFromNetwork();
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'New query');
        response.complete(http.Response(jsonEncode(_results), 200));
        await search;
        await tester.pumpAndSettle();
        expect(find.text('Song [Official Audio]'), findsNothing);
        expect(state.syncs, 0);
      },
      (request) {
        expect(request.url.path, _searchPath);
        return response.future;
      },
    );
  });

  for (final (language, title) in [
    ('en', 'YouTube results'),
    ('ja', 'YouTubeの検索結果'),
  ]) {
    testWidgets('the $language search dialog fits a narrow screen', (
      tester,
    ) async {
      await withScreen(
        tester,
        (state) async {
          await tester.enterText(find.byType(TextField), 'Song Artist');
          await tester.pump();
          await tester.tap(find.widgetWithIcon(IconButton, Icons.search));
          await tester.pumpAndSettle();
          expect(find.text(title), findsOneWidget);
          expect(find.text(tr('search_youtube_choose')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.text(title), findsNothing);
          expect(state.syncs, 0);
        },
        (request) async {
          expect(request.url.path, _searchPath);
          return http.Response(jsonEncode(_results), 200);
        },
        language: language,
        scale: 2,
      );
    });
  }
}

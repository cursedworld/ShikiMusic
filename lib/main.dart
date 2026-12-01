import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_discord_rpc/flutter_discord_rpc.dart';
import 'dart:convert';
import 'dart:io';

import 'app_paths.dart';
import 'app_build_info.dart';
import 'atomic_file_store.dart';
import 'custom_background.dart';
import 'discord_status.dart';
import 'downloaded_only.dart';
import 'globals.dart';
import 'lyrics_background_blur.dart';
import 'lyrics_text_size.dart';
import 'perf/frame_metrics.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart';
import 'server_config.dart';
import 'track_transition_mode.dart';
import 'library_transfer.dart';
import 'localization.dart';
import 'mobile_motion.dart';

final _navigatorKey = GlobalKey<NavigatorState>();

void _assertPerformanceIsolation() {
  final benchmarkLaunchRequested =
      Platform.environment['SHIKI_PERF_RUN_ID']?.trim().isNotEmpty == true ||
      Platform.environment['SHIKI_PERF_EXPECTED_DATA_DIR']?.trim().isNotEmpty ==
          true ||
      Platform.environment['SHIKI_PERF_EXPECTED_SERVER_URL']
              ?.trim()
              .isNotEmpty ==
          true;
  if (!PerformanceFrameMonitor.enabled) {
    if (benchmarkLaunchRequested) {
      throw StateError('Benchmark collector requires an instrumented build.');
    }
    return;
  }

  final expectedDataDirectory = Platform
      .environment['SHIKI_PERF_EXPECTED_DATA_DIR']
      ?.trim();
  final expectedServerUrl = Platform
      .environment['SHIKI_PERF_EXPECTED_SERVER_URL']
      ?.trim();
  if (expectedDataDirectory == null || expectedDataDirectory.isEmpty) {
    throw StateError('Benchmark expected data directory is missing.');
  }
  if (expectedServerUrl != benchmarkServerBaseUrl ||
      configuredServerBaseUrl != benchmarkServerBaseUrl) {
    throw StateError('Benchmark server isolation configuration mismatch.');
  }
  if (!hasAppDataDirectoryOverride ||
      !_sameAbsolutePath(appDataDirectoryOverride, expectedDataDirectory)) {
    throw StateError('Benchmark data directory isolation mismatch.');
  }
}

bool _sameAbsolutePath(String first, String second) {
  String normalize(String value) {
    final path = Directory(
      value,
    ).absolute.path.replaceAll('/', Platform.pathSeparator);
    return Platform.isWindows ? path.toLowerCase() : path;
  }

  return normalize(first) == normalize(second);
}

Future<void> _loadSavedSettings() async {
  try {
    final appDir = await getShikiDataDirectory();
    globalLocalPath = appDir.path;

    final file = File('${appDir.path}/shiki_settings.json');
    if (!hasAppDataDirectoryOverride) {
      final documents = await getDocumentsRootDirectory();
      final oldFile = File('${documents.path}/shiki_settings.json');
      if (!file.existsSync() && oldFile.existsSync()) {
        try {
          await atomicFileStore.writeBytes(file, await oldFile.readAsBytes());
        } catch (_) {}
      }
    }

    if (await file.exists()) {
      final data = jsonDecode(await file.readAsString());
      if (data is Map) {
        discordPrivacyNotifier.value = discordPrivacyFromSettings(data);
      }
      // A benchmark must never pick up a real server from copied preferences.
      if (!PerformanceFrameMonitor.enabled && data is Map) {
        downloadedOnly.value = downloadedOnlyFromSettings(data);
        restoreSavedServerBaseUrl(data['serverBaseUrl'] as String?);
      }

      // Restore accent color
      final colorKey = data['themeColor'] ?? 'color_red';
      if (colorKey == 'custom' && data['accentColor'] != null) {
        accentColorNotifier.value = Color(data['accentColor'] as int);
      } else if (themeColors.containsKey(colorKey)) {
        accentColorNotifier.value = themeColors[colorKey]!;
      }

      // Restore custom background
      customBackgroundNotifier.value = await availableCustomBackground(
        appDir,
        data['customBackground'],
      );
      backgroundDimmingNotifier.value = backgroundDimmingFromSettings(
        data['backgroundDimming'],
      );
      compactTrackListNotifier.value = data['compactTrackList'] == true;
      hideTooltipsNotifier.value = data['hideTooltips'] == true;
      lyricsTextSizeNotifier.value = LyricsTextSize.fromSettings(
        data['lyricsTextSize'],
      );
      lyricsBackgroundBlurNotifier.value = lyricsBackgroundBlurFromSettings(
        data['lyricsBackgroundBlur'],
      );

      // Restore language
      languageNotifier.value = data['language'] ?? 'ru';

      // Restore vinyl rotation setting
      vinylRotationNotifier.value = data['vinylRotation'] ?? true;

      // Restore video clip setting
      playVideoClipNotifier.value = data['playVideoClip'] ?? false;
      trackTransitionModeNotifier.value = TrackTransitionMode.fromSettings(
        data['trackTransitionMode'],
        data['smoothTrackTransitions'],
      );
      replayGainEnabledNotifier.value = data['replayGainEnabled'] == true;

      // Restore discord github button setting
      discordShowGitHubButtonNotifier.value =
          data['discordShowGitHubButton'] ?? true;
      discordLyricsStatusNotifier.value = data['discordLyricsStatus'] == true;
    }
  } catch (_) {}
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _assertPerformanceIsolation();
  String? transferNotice;
  if (!PerformanceFrameMonitor.enabled) {
    final directory = await getShikiDataDirectory();
    if (await File('${directory.path}/transfer_pending.json').exists()) {
      runApp(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Color(0xFF161416),
            body: Center(child: CircularProgressIndicator()),
          ),
        ),
      );
      try {
        if (await applyPendingLibraryImport(directory)) {
          transferNotice = 'transfer_applied';
        }
      } catch (error) {
        transferNotice = 'Import failed: $error';
      }
    }
  }

  // Limit image cache to reduce memory usage
  PaintingBinding.instance.imageCache.maximumSize = 50;
  PaintingBinding.instance.imageCache.maximumSizeBytes =
      100 * 1024 * 1024; // 100 MB

  // Load saved settings early so the first frame uses the right theme
  await Future.wait([_loadSavedSettings(), loadAppBuildInfo()]);

  // Compiled out of normal builds. Benchmark builds opt in explicitly with
  // --dart-define=SHIKI_PERF_METRICS=true.
  if (PerformanceFrameMonitor.enabled) {
    await PerformanceFrameMonitor.install();
  }

  if (isDesktop && !PerformanceFrameMonitor.enabled) {
    try {
      await FlutterDiscordRPC.initialize("1480246072042590219");
    } catch (e) {
      debugPrint('Discord RPC init failed: $e');
    }
  } else {
    // Disabled audio_service on Android to prevent conflicts with flutter_media_session
    isAudioServiceActive = false;
  }

  runApp(const MyApp());
  if (transferNotice != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _navigatorKey.currentContext;
      if (context == null) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('transfer_title')),
          content: Text(
            transferNotice == 'transfer_applied'
                ? tr('transfer_applied')
                : transferNotice!,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('ok')),
            ),
          ],
        ),
      );
    });
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuild the entire theme when accent color or language changes
    return ValueListenableBuilder<Color>(
      valueListenable: accentColorNotifier,
      builder: (context, accent, _) {
        return ValueListenableBuilder<String>(
          valueListenable: languageNotifier,
          builder: (context, lang, _) {
            return MaterialApp(
              navigatorKey: _navigatorKey,
              debugShowCheckedModeBanner: false,
              title: "ShikiMusic",
              builder: (_, child) => ValueListenableBuilder<bool>(
                valueListenable: hideTooltipsNotifier,
                child: child,
                builder: (_, hidden, child) =>
                    TooltipVisibility(visible: !hidden, child: child!),
              ),
              locale: Locale(lang),
              supportedLocales: appSupportedLocales,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: ThemeData.dark().copyWith(
                pageTransitionsTheme: PageTransitionsTheme(
                  builders: {
                    ...const PageTransitionsTheme().builders,
                    TargetPlatform.android:
                        const MobilePageTransitionsBuilder(),
                  },
                ),
                colorScheme: ColorScheme.dark(
                  primary: accent,
                  secondary: accent,
                  surface: const Color(0xFF121212),
                  onSurface: Colors.white,
                  onPrimary: Colors.white,
                  onSecondary: Colors.white,
                ),
                scaffoldBackgroundColor: const Color(0xFF000000),
                appBarTheme: AppBarTheme(
                  backgroundColor: const Color(0xFF121212),
                  foregroundColor: Colors.white,
                  iconTheme: const IconThemeData(color: Colors.white),
                  titleTextStyle: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                progressIndicatorTheme: ProgressIndicatorThemeData(
                  color: accent,
                ),
                floatingActionButtonTheme: FloatingActionButtonThemeData(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                ),
                sliderTheme: SliderThemeData(
                  activeTrackColor: accent,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: accent,
                  trackHeight: 4.0,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6.0,
                  ),
                ),
              ),
              home: const MainAppScreen(),
            );
          },
        );
      },
    );
  }
}

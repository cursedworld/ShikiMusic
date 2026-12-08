import 'package:flutter/material.dart';
import 'dart:io';
import 'dart:convert';

import 'audio_handler.dart';
import 'custom_background.dart';
import 'discord_status.dart';
import 'downloaded_only.dart';
import 'local_music_catalog.dart';
import 'lyrics_background_blur.dart';
import 'lyrics_text_size.dart';
import 'sha256_hex.dart';
import 'track_transition_mode.dart';

// ── Enums ──────────────────────────────────────────────────────────────────

enum LoopMode {
  list(1),
  one(2);

  const LoopMode(this.storedValue);
  final int storedValue;

  // Keep the old on-disk indices: legacy 0 now means queue repeat.
  static LoopMode fromStoredValue(Object? value) =>
      value is int && value == one.storedValue ? one : list;
}

// ── Models ─────────────────────────────────────────────────────────────────

class LyricLine {
  final Duration time;
  final String txt;
  final String textPayload;
  final int? sourceLine;
  LyricLine(this.time, this.textPayload, this.txt, {this.sourceLine});
}

// ── Global state ───────────────────────────────────────────────────────────

List<LyricLine> globalLyrics = [];
String noLrcData = "";
bool lrcLoading = false;
ValueNotifier<int> uiSignal = ValueNotifier(0);
int currentLine = -1;
ValueNotifier<dynamic> activeTrackNotifier = ValueNotifier(null);
String globalLocalPath = "";

// ── Reactive notifiers for cross-screen state ─────────────────────────────

ValueNotifier<bool> isPlayingNotifier = ValueNotifier(false);
ValueNotifier<bool> isShuffledNotifier = ValueNotifier(false);
ValueNotifier<Color> accentColorNotifier = ValueNotifier(
  const Color(0xFFFF5252),
);
ValueNotifier<String> languageNotifier = ValueNotifier('ru');
ValueNotifier<String?> customBackgroundNotifier = ValueNotifier(null);
final backgroundDimmingNotifier = ValueNotifier(defaultBackgroundDimming);
final musicVisualizerEnabledNotifier = ValueNotifier(false);
final compactTrackListNotifier = ValueNotifier(false);
final hideTooltipsNotifier = ValueNotifier(false);
final lyricsTextSizeNotifier = ValueNotifier(LyricsTextSize.normal);
final lyricsBackgroundBlurNotifier = ValueNotifier(defaultLyricsBackgroundBlur);
const compactTrackRowGap = 2.0;
ValueNotifier<bool> playVideoClipNotifier = ValueNotifier(false);
final trackTransitionModeNotifier = ValueNotifier(TrackTransitionMode.off);
final replayGainEnabledNotifier = ValueNotifier(false);
ValueNotifier<bool> discordShowGitHubButtonNotifier = ValueNotifier(true);
ValueNotifier<bool> discordLyricsStatusNotifier = ValueNotifier(false);
final discordPrivacyNotifier = ValueNotifier(defaultDiscordPrivacy);

void restoreSavedVisualPreferences(Map<String, dynamic> settings) {
  musicVisualizerEnabledNotifier.value =
      settings['musicVisualizerEnabled'] == true;
  compactTrackListNotifier.value = settings['compactTrackList'] == true;
  hideTooltipsNotifier.value = settings['hideTooltips'] == true;
  lyricsTextSizeNotifier.value = LyricsTextSize.fromSettings(
    settings['lyricsTextSize'],
  );
  lyricsBackgroundBlurNotifier.value = lyricsBackgroundBlurFromSettings(
    settings['lyricsBackgroundBlur'],
  );
}

// ── Track duration cache (populated as songs are played) ──────────────────

Map<int, int> trackDurations = {};

// ── Audio service globals ──────────────────────────────────────────────────

late AudioPlayerHandler audioHandler;
bool isAudioServiceActive = false;

// ── Platform helpers ───────────────────────────────────────────────────────

bool get isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

final Map<String, ImageProvider> _coverCache = {};
final ImageProvider _emptyCover = MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
  ),
);

String getCoverFileName(dynamic currentObject) {
  if (currentObject == null ||
      currentObject['album'] == null ||
      currentObject['album']['cover'] == null) {
    return 'default.jpg';
  }
  final coverUrl = currentObject['album']['cover'].toString();
  try {
    final uri = Uri.parse(coverUrl);
    if (uri.pathSegments.isNotEmpty) {
      return uri.pathSegments.last;
    }
  } catch (_) {}
  return 'default.jpg';
}

String? getVersionedCoverName(dynamic track) {
  final version = track['album']?['cover_version']?.toString();
  if (version == null || !isSha256Hex(version)) {
    return null;
  }
  return 'cover_${track['id']}_$version.jpg';
}

/// Returns [FileImage] if a local cover exists, otherwise [NetworkImage].
/// Results are cached to avoid rebuilding the provider on every frame.
ImageProvider getPictureProvider(dynamic currentObject) {
  final id = currentObject['id'] as int;
  final localOnly = downloadedOnly.value;
  final ownDigest = localTrackDigest(currentObject);
  if (ownDigest != null) {
    final album = currentObject['album'];
    final coverUrl = album?['cover']?.toString() ?? '';
    final artist = album?['artist'];
    final key =
        '$id-local:$ownDigest|$globalLocalPath|$coverUrl|${artist?['photo']}|$localOnly';
    final cached = _coverCache[key];
    if (cached != null) return cached;
    final cover = _ownCover(ownDigest);
    final provider = cover != null
        ? FileImage(cover)
        : !localOnly && coverUrl.isNotEmpty
        ? NetworkImage(coverUrl)
        : getArtistPhotoProvider(artist) ?? _emptyCover;
    return _rememberCover(key, provider);
  }
  final coverFileName = getCoverFileName(currentObject);
  final coverUrl = currentObject['album']?['cover']?.toString().trim() ?? '';
  final versionedName = getVersionedCoverName(currentObject);
  final artist = currentObject['album']?['artist'];
  final cacheKey =
      '$id-$coverFileName|$versionedName|$globalLocalPath|$coverUrl|'
      'artist:${artist?['id']}|${artist?['photo']}|${artist?['photo_version']}|$localOnly';
  final cached = _coverCache[cacheKey];
  if (cached != null) return cached;

  ImageProvider provider;
  if (globalLocalPath.isNotEmpty) {
    final localImage = File('$globalLocalPath/cover_${id}_$coverFileName');
    final fallbackImage = File('$globalLocalPath/cover_$id.jpg');
    final versionedImage = versionedName == null
        ? null
        : File('$globalLocalPath/$versionedName');
    if (versionedImage != null &&
        versionedImage.existsSync() &&
        versionedImage.lengthSync() > 0) {
      provider = FileImage(versionedImage);
    } else if (localImage.existsSync() && localImage.lengthSync() > 0) {
      provider = FileImage(localImage);
    } else if (fallbackImage.existsSync() && fallbackImage.lengthSync() > 0) {
      provider = FileImage(fallbackImage);
    } else {
      provider = localOnly || coverUrl.isEmpty
          ? getArtistPhotoProvider(artist) ?? _emptyCover
          : NetworkImage(coverUrl);
    }
  } else {
    provider = localOnly || coverUrl.isEmpty
        ? getArtistPhotoProvider(artist) ?? _emptyCover
        : NetworkImage(coverUrl);
  }

  return _rememberCover(cacheKey, provider);
}

ImageProvider _rememberCover(String key, ImageProvider provider) {
  // Simple LRU-like eviction when cache grows too large
  if (_coverCache.length > 150) {
    _coverCache.remove(_coverCache.keys.first);
  }
  _coverCache[key] = provider;
  return provider;
}

File? _ownCover(String digest) {
  if (globalLocalPath.isEmpty) return null;
  try {
    final cover = resolveLocalMusicAsset(
      Directory(globalLocalPath),
      localCoverName(digest),
    );
    return cover.existsSync() && cover.lengthSync() > 0 ? cover : null;
  } on FileSystemException {
    return null;
  }
}

/// Returns a [Uri] pointing to the local cover file if it exists,
/// otherwise falls back to the network URL.
/// Used for Android notification artwork.
Uri? getArtUri(dynamic track) {
  final ownDigest = localTrackDigest(track);
  if (ownDigest != null) {
    final cover = _ownCover(ownDigest);
    if (cover != null) return Uri.file(cover.path);
  }
  final id = track['id'] as int;
  final coverFileName = getCoverFileName(track);
  if (globalLocalPath.isNotEmpty) {
    final versionedName = getVersionedCoverName(track);
    if (versionedName != null) {
      final versioned = File('$globalLocalPath/$versionedName');
      if (versioned.existsSync() && versioned.lengthSync() > 0) {
        return Uri.file(versioned.path);
      }
    }
    final localCover = File('$globalLocalPath/cover_${id}_$coverFileName');
    if (localCover.existsSync() && localCover.lengthSync() > 0) {
      return Uri.file(localCover.path);
    }
    final fallbackCover = File('$globalLocalPath/cover_$id.jpg');
    if (fallbackCover.existsSync() && fallbackCover.lengthSync() > 0) {
      return Uri.file(fallbackCover.path);
    }
  }
  final coverUrl = track['album']?['cover']?.toString().trim() ?? '';
  if (!downloadedOnly.value && coverUrl.isNotEmpty) return Uri.parse(coverUrl);
  final artistPhoto = getArtistPhotoProvider(track['album']?['artist']);
  if (artistPhoto is FileImage) return Uri.file(artistPhoto.file.path);
  if (artistPhoto is NetworkImage) return Uri.tryParse(artistPhoto.url);
  return null;
}

/// Returns an [ImageProvider] for an artist avatar/photo.
ImageProvider? getArtistPhotoProvider(dynamic artistData) {
  if (artistData == null) return null;
  final artistId = artistData is Map ? artistData['id'] : null;
  if (artistId != null && globalLocalPath.isNotEmpty) {
    final version = artistData['photo_version']?.toString();
    if (version != null && isSha256Hex(version)) {
      final versioned = File(
        '$globalLocalPath/artist_${artistId}_$version.jpg',
      );
      if (versioned.existsSync() && versioned.lengthSync() > 0) {
        return FileImage(versioned);
      }
    }
    final localPhoto = File('$globalLocalPath/artist_$artistId.jpg');
    if (localPhoto.existsSync() && localPhoto.lengthSync() > 0) {
      return FileImage(localPhoto);
    }
  }

  final photoUrl = artistData is Map ? artistData['photo']?.toString() : null;
  if (downloadedOnly.value || photoUrl == null || photoUrl.isEmpty) return null;

  return NetworkImage(photoUrl);
}

/// Clears the in-memory cover cache. Call this after cache wipe.
void clearCoverCache() => _coverCache.clear();

/// Refresh only the provider whose local cover was written or removed.
void invalidateTrackCover(int trackId) =>
    _coverCache.removeWhere((key, _) => key.startsWith('$trackId-'));

void invalidateArtistPhoto(int artistId) =>
    _coverCache.removeWhere((key, _) => key.contains('|artist:$artistId|'));

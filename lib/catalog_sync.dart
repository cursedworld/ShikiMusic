import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum CatalogSyncPhase { idle, checking, synced, offline, error }

class CatalogSyncStatus extends ChangeNotifier {
  CatalogSyncPhase phase = CatalogSyncPhase.idle;
  DateTime? lastSuccess;

  void checking() => _update(CatalogSyncPhase.checking);

  void reset() => _update(CatalogSyncPhase.idle);

  void succeeded({DateTime? at}) {
    lastSuccess = at ?? DateTime.now();
    _update(CatalogSyncPhase.synced, force: true);
  }

  void failed(Object error) {
    final offline =
        error is SocketException ||
        error is TimeoutException ||
        error is http.ClientException;
    _update(offline ? CatalogSyncPhase.offline : CatalogSyncPhase.error);
  }

  void _update(CatalogSyncPhase next, {bool force = false}) {
    if (!force && phase == next) return;
    phase = next;
    notifyListeners();
  }
}

/// Decode directly from UTF-8. Share only immutable text, never editable maps.
/// The lookup table lives for one read, not for the lifetime of the player.
Converter<List<int>, Object?> _libraryDecoder(Iterable<dynamic> catalog) {
  final strings = <String>{
    for (final track in catalog)
      if (track is Map && track['lyrics'] is String) track['lyrics'] as String,
  };
  final decoder = JsonDecoder((key, value) {
    if (value is String &&
        (key == 'bio' || key == 'lyrics') &&
        value.isNotEmpty &&
        !strings.add(value)) {
      return strings.lookup(value);
    }
    return value;
  });
  return utf8.decoder.fuse(decoder);
}

Object? decodeLibraryJson(List<int> bytes) =>
    _libraryDecoder(const []).convert(bytes);

Future<Object?> readLibraryJson(
  File file, {
  Iterable<dynamic> catalog = const [],
}) => file.openRead().transform(_libraryDecoder(catalog)).single;

/// Validate the whole response before any live queue or offline cache changes.
List<dynamic> decodeTrackCatalog(
  List<int> bytes, {
  bool hasCachedTracks = false,
}) {
  final decoded = decodeLibraryJson(bytes);
  if (decoded is! List || (hasCachedTracks && decoded.isEmpty)) {
    throw const FormatException('Invalid or unexpectedly empty track catalog.');
  }
  final ids = <int>{};
  for (final track in decoded) {
    if (track is! Map ||
        track['id'] is! int ||
        (track['id'] as int) <= 0 ||
        !ids.add(track['id'] as int) ||
        track['title'] is! String ||
        (track['artists'] != null && track['artists'] is! List) ||
        (track['album'] != null && track['album'] is! Map)) {
      throw const FormatException('Invalid track in catalog.');
    }
  }
  return decoded;
}

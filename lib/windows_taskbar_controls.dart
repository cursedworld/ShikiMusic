import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

typedef WindowsTaskbarPreview = ({
  int trackId,
  String title,
  String artist,
  ImageProvider? artwork,
});

/// Event-driven Windows thumbnail and controls. No polling or progress timer.
class WindowsTaskbarControls {
  WindowsTaskbarControls({
    required this.onAction,
    MethodChannel channel = const MethodChannel('shiki/taskbar_controls'),
    bool? supported,
  }) : _channel = channel,
       _supported = supported ?? Platform.isWindows {
    if (_supported) _channel.setMethodCallHandler(_handleCall);
  }

  final FutureOr<void> Function(String action) onAction;
  final MethodChannel _channel;
  final bool _supported;
  bool _disposed = false;
  bool _hasTrack = false;
  String? _lastState;
  static const _artworkLimit = 128;
  WindowsTaskbarPreview? _preview;
  Map<String, Object>? _artworkPixels;
  void Function()? _cancelArtwork;
  int _artworkGeneration = 0;

  Future<void> _handleCall(MethodCall call) async {
    if (_disposed ||
        !_hasTrack ||
        call.method != 'action' ||
        !const [
          'favorite',
          'previous',
          'toggle',
          'next',
        ].contains(call.arguments)) {
      return;
    }
    await onAction(call.arguments as String);
  }

  Future<void> update({
    required bool hasTrack,
    required bool playing,
    required bool favorite,
    required String favoriteTip,
    required String previousTip,
    required String playPauseTip,
    required String nextTip,
    bool hideTooltips = false,
  }) async {
    if (!_supported || _disposed) return;
    _hasTrack = hasTrack;
    final state = <String, Object>{
      'hasTrack': hasTrack,
      'playing': hasTrack && playing,
      'favorite': hasTrack && favorite,
      'favoriteTip': hideTooltips ? '' : favoriteTip,
      'previousTip': hideTooltips ? '' : previousTip,
      'playPauseTip': hideTooltips ? '' : playPauseTip,
      'nextTip': hideTooltips ? '' : nextTip,
    };
    final signature = jsonEncode(state);
    if (signature == _lastState) return;
    _lastState = signature;
    try {
      await _channel.invokeMethod<void>('update', state);
    } on MissingPluginException {
      if (_lastState == signature) _lastState = null;
    } on PlatformException {
      if (_lastState == signature) _lastState = null;
    }
  }

  void updatePreview(WindowsTaskbarPreview? preview) {
    if (!_supported || _disposed) return;
    final before = _preview;
    final sameArtwork =
        before?.trackId == preview?.trackId &&
        identical(before?.artwork, preview?.artwork);
    if (sameArtwork &&
        before?.title == preview?.title &&
        before?.artist == preview?.artist) {
      return;
    }
    _preview = preview;
    if (!sameArtwork) {
      _artworkGeneration++;
      _cancelArtwork?.call();
      _artworkPixels = null;
    }
    unawaited(_publishPreview());
    final artwork = preview?.artwork;
    if (!sameArtwork && artwork != null) {
      _listenForArtwork(artwork, _artworkGeneration);
    }
  }

  void _listenForArtwork(ImageProvider artwork, int generation) {
    final small = ResizeImage(
      artwork,
      width: _artworkLimit,
      height: _artworkLimit,
      policy: ResizeImagePolicy.fit,
    );
    final stream = small.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void detach() {
      _cancelArtwork = null;
      stream.removeListener(listener);
      // The dedicated thumbnail size must not accumulate in the image cache.
      unawaited(small.evict());
    }

    listener = ImageStreamListener((frame, _) {
      detach();
      unawaited(_publishArtwork(frame, generation));
    }, onError: (_, _) => detach());
    _cancelArtwork = detach;
    stream.addListener(listener);
  }

  Future<void> _publishArtwork(ImageInfo frame, int generation) async {
    try {
      final image = frame.image;
      if (image.width > _artworkLimit ||
          image.height > _artworkLimit ||
          (image.width <= 1 && image.height <= 1)) {
        return;
      }
      // Raw RGBA is premultiplied; native code swaps R and B for GDI+.
      // https://api.flutter.dev/flutter/dart-ui/ImageByteFormat.html
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null || _disposed || generation != _artworkGeneration) {
        return;
      }
      _artworkPixels = {
        'width': image.width,
        'height': image.height,
        'rgba': bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        ),
      };
      await _publishPreview();
    } catch (_) {
      // A missing or undecodable cover does not hide the new track name.
    } finally {
      frame.dispose();
    }
  }

  Future<void> _publishPreview() async {
    final preview = _preview;
    try {
      await _channel.invokeMethod<void>(
        'preview',
        preview == null
            ? null
            : {
                'title': preview.title,
                'artist': preview.artist,
                ...?_artworkPixels,
              },
      );
    } on MissingPluginException {
      // Older runners still support the original thumbnail toolbar.
    } on PlatformException {
      // Optional shell integration: keep playing if DWM rejects the preview.
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelArtwork?.call();
    _preview = null;
    _artworkPixels = null;
    if (_supported) _channel.setMethodCallHandler(null);
  }
}

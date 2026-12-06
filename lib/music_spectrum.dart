import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const musicSpectrumBandCount = 24;

bool get supportsMusicSpectrumPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

const _capabilities = MethodChannel('shiki/music_spectrum_capabilities');
const _spectrum = EventChannel('shiki/music_spectrum');

Future<bool> isMusicSpectrumAvailable() async {
  if (!supportsMusicSpectrumPlatform) return false;
  try {
    return await _capabilities.invokeMethod<bool>('available') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

Stream<Float32List> musicSpectrumFrames() => _spectrum
    .receiveBroadcastStream()
    .where(
      (frame) => frame is Float32List && frame.length == musicSpectrumBandCount,
    )
    .cast<Float32List>();

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shiki/windows_taskbar_controls.dart';

Uint8List coverPixels(int red, int blue) {
  final image = img.Image(width: 256, height: 192)
    ..clear(img.ColorRgb8(red, 0, blue));
  return img.encodePng(image);
}

class _DelayedCover extends ImageProvider<_DelayedCover> {
  final available = Completer<void>();
  final decoded = Completer<void>();

  @override
  Future<_DelayedCover> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _DelayedCover key,
    ImageDecoderCallback decode,
  ) {
    final stream = MultiFrameImageStreamCompleter(
      codec: available.future.then(
        (_) async =>
            decode(await ui.ImmutableBuffer.fromUint8List(coverPixels(255, 0))),
      ),
      scale: 1,
    );
    late final ImageStreamListener witness;
    witness = ImageStreamListener((image, _) {
      image.dispose();
      stream.removeListener(witness);
      decoded.complete();
    });
    stream.addListener(witness);
    return stream;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('shiki/taskbar_controls');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> updates;
  late List<String> actions;
  late WindowsTaskbarControls controls;

  setUp(() {
    updates = [];
    actions = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      updates.add(call);
      return null;
    });
    controls = WindowsTaskbarControls(
      channel: channel,
      supported: true,
      onAction: actions.add,
    );
  });
  tearDown(() {
    controls.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> state({
    bool hasTrack = true,
    bool playing = false,
    bool favorite = false,
    bool hideTooltips = false,
  }) => controls.update(
    hasTrack: hasTrack,
    playing: playing,
    favorite: favorite,
    hideTooltips: hideTooltips,
    favoriteTip: favorite ? 'Remove favorite' : 'Add favorite',
    previousTip: 'Previous',
    playPauseTip: playing ? 'Pause' : 'Play',
    nextTip: 'Next',
  );

  Future<void> click(String action) async {
    final reply = Completer<void>();
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('action', action),
      ),
      (_) => reply.complete(),
    );
    await reply.future;
  }

  test(
    'empty queue disables controls; repeated state never polls native toolbar',
    () async {
      await state(hasTrack: false, playing: true, favorite: true);
      expect(updates.single.arguments['hasTrack'], isFalse);
      expect(updates.single.arguments['playing'], isFalse);
      expect(updates.single.arguments['favorite'], isFalse);
      for (var i = 0; i < 100; i++) {
        await state(hasTrack: false, playing: true, favorite: true);
      }
      expect(updates.length, 1);
      await click('next');
      expect(actions, isEmpty);
    },
  );

  test('all four actions dispatch to playback and favorite handlers', () async {
    await state();
    for (final action in ['favorite', 'previous', 'toggle', 'next']) {
      await click(action);
    }
    await click('unsupported');
    expect(actions, ['favorite', 'previous', 'toggle', 'next']);
  });

  test('pause and favorite states refresh icons and tooltips', () async {
    await state();
    await state(playing: true);
    await state(playing: true, favorite: true);
    await state(playing: false, favorite: true);
    expect(updates.length, 4);
    expect(updates[1].arguments['playPauseTip'], 'Pause');
    expect(updates[2].arguments['favorite'], isTrue);
    expect(updates.last.arguments['playPauseTip'], 'Play');
  });

  test('clearing the thumbnail tooltips keeps the four actions', () async {
    const tips = ['favoriteTip', 'previousTip', 'playPauseTip', 'nextTip'];
    await state(playing: true);
    expect(tips.map((key) => updates.single.arguments[key]), [
      'Add favorite',
      'Previous',
      'Pause',
      'Next',
    ]);
    await state(playing: true, hideTooltips: true);
    final hidden = updates.last.arguments as Map;
    expect(tips.map((key) => hidden[key]), everyElement(isEmpty));
    expect(hidden['hasTrack'], isTrue);
    expect(hidden['playing'], isTrue);
    for (final action in ['favorite', 'previous', 'toggle', 'next']) {
      await click(action);
    }
    expect(actions, ['favorite', 'previous', 'toggle', 'next']);
    await state(playing: false, favorite: true);
    expect(tips.map((key) => updates.last.arguments[key]), [
      'Remove favorite',
      'Previous',
      'Play',
      'Next',
    ]);
  });

  test(
    'window preview refreshes on track change, independent of the buttons',
    () async {
      const preview = (
        trackId: 1,
        title: 'Same title',
        artist: 'Band',
        artwork: null,
      );
      await state(playing: true);
      controls.updatePreview(preview);
      for (var i = 0; i < 100; i++) {
        controls.updatePreview(preview);
      }
      await state(playing: true);
      controls.updatePreview((
        trackId: 2,
        title: 'Same title',
        artist: 'Band',
        artwork: null,
      ));
      controls.updatePreview(null);
      expect(updates.map((call) => call.method), [
        'update',
        'preview',
        'preview',
        'preview',
      ]);
      expect(updates.last.arguments, isNull);
    },
  );

  test(
    'late artwork cannot replace the next track and the bitmap stays small',
    () async {
      final blue = Completer<Map>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        updates.add(call);
        final args = call.arguments as Map;
        if (args['title'] == 'New' && args.containsKey('rgba')) {
          blue.complete(args);
        }
        return null;
      });
      final delayed = _DelayedCover();
      controls.updatePreview((
        trackId: 1,
        title: 'Old',
        artist: 'A',
        artwork: delayed,
      ));
      controls.updatePreview((
        trackId: 2,
        title: 'New',
        artist: 'B',
        artwork: MemoryImage(coverPixels(0, 255)),
      ));
      expect(updates.last.arguments, {'title': 'New', 'artist': 'B'});
      final preview = await blue.future.timeout(const Duration(seconds: 3));
      expect((preview['width'], preview['height']), (128, 96));
      final rgba = preview['rgba'] as Uint8List;
      expect(rgba, hasLength(128 * 96 * 4));
      expect(rgba.take(4), [0, 0, 255, 255]);
      delayed.available.complete();
      await delayed.decoded.future.timeout(const Duration(seconds: 3));
      expect(
        updates.where((call) => (call.arguments as Map).containsKey('rgba')),
        hasLength(1),
      );
      expect(updates.last.arguments, same(preview));
    },
  );

  test(
    'missing or temporarily failing native bridge never breaks playback',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      await state();
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'unavailable'),
      );
      await state();
      messenger.setMockMethodCallHandler(channel, (call) async {
        updates.add(call);
        return null;
      });
      await state();
      expect(updates.length, 1);
    },
  );

  test(
    'non-Windows platforms never call native code; disposal stops updates',
    () async {
      controls.dispose();
      controls = WindowsTaskbarControls(
        channel: channel,
        supported: false,
        onAction: actions.add,
      );
      await state();
      controls.dispose();
      await state(playing: true);
      expect(updates, isEmpty);
    },
  );
}

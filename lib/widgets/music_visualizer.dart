import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../music_spectrum.dart';

/// A decorative layer under the library list; never handles taps or focus.
class MusicVisualizer extends StatelessWidget {
  const MusicVisualizer({
    super.key,
    required this.enabled,
    required this.playing,
  });

  final ValueListenable<bool> enabled;
  final ValueListenable<bool> playing;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: enabled,
    child: _RunningVisualizer(playing: playing),
    builder: (_, enabled, layer) => enabled ? layer! : const SizedBox.shrink(),
  );
}

class _RunningVisualizer extends StatefulWidget {
  const _RunningVisualizer({required this.playing});

  final ValueListenable<bool> playing;

  @override
  State<_RunningVisualizer> createState() => _RunningVisualizerState();
}

class _RunningVisualizerState extends State<_RunningVisualizer>
    with WidgetsBindingObserver {
  final _levels = ValueNotifier<Float32List?>(null);
  StreamSubscription<Float32List>? _subscription;
  Future<bool>? _available;
  int _generation = 0;
  bool _visible = false;
  bool _foreground = false;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    widget.playing.addListener(_syncCapture);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Read each dependency even when the others have disabled the layer.
    final currentRoute = ModalRoute.isCurrentOf(context) ?? true;
    final tickersEnabled = TickerMode.valuesOf(context).enabled;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _visible = currentRoute && tickersEnabled && !reduceMotion;
    _syncCapture();
  }

  @override
  void didUpdateWidget(covariant _RunningVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      oldWidget.playing.removeListener(_syncCapture);
      widget.playing.addListener(_syncCapture);
      _syncCapture();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncCapture();
  }

  void _syncCapture() {
    final active = _visible && _foreground && widget.playing.value;
    if (active == _active) return;
    _active = active;
    final generation = ++_generation;
    if (active) {
      unawaited(_startCapture(generation));
    } else {
      _cancelCapture();
      _levels.value = null;
    }
  }

  Future<void> _startCapture(int generation) async {
    if (!await (_available ??= isMusicSpectrumAvailable()) ||
        !mounted ||
        generation != _generation) {
      return;
    }
    _subscription = musicSpectrumFrames().listen((frame) {
      final visible = frame.any((level) => level.isFinite && level > .015);
      final next = visible ? frame : null;
      if (!listEquals(_levels.value, next)) _levels.value = next;
    }, onError: (Object _) => _levels.value = null);
  }

  void _cancelCapture() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.playing.removeListener(_syncCapture);
    ++_generation;
    _cancelCapture();
    _levels.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final left = math.min(30.0, bounds.maxWidth * .07);
          final stride = math.min(
            9.0,
            bounds.maxWidth * .42 / musicSpectrumBandCount,
          );
          final height = math.min(210.0, bounds.maxHeight * .32);
          // Keep the original bottom-left origin, but only repaint the bars.
          return Align(
            alignment: Alignment.bottomLeft,
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size(
                  (left + stride * musicSpectrumBandCount).ceilToDouble(),
                  (height + 4).ceilToDouble(),
                ),
                painter: _SpectrumPainter(
                  _levels,
                  Theme.of(context).colorScheme.primary,
                  left: left,
                  stride: stride,
                  height: height,
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(
    this.levels,
    this.accent, {
    required this.left,
    required this.stride,
    required this.height,
  }) : super(repaint: levels);

  final ValueListenable<Float32List?> levels;
  final Color accent;
  final double left;
  final double stride;
  final double height;

  @override
  void paint(Canvas canvas, Size size) {
    final bands = levels.value;
    if (bands == null || size.isEmpty) return;

    final bottom = size.height - 4;
    final width = stride * .55;
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(0, bottom - height),
        Offset(0, bottom),
        [
          accent.withValues(alpha: .07),
          accent.withValues(alpha: .19),
          accent.withValues(alpha: .35),
        ],
        [0, .62, 1],
      );
    for (var i = 0; i < bands.length; i++) {
      final band = bands[i];
      if (!band.isFinite || band <= .015) continue;
      final barHeight = band.clamp(0.0, 1.0) * height;
      final rect = Rect.fromLTWH(
        left + i * stride,
        bottom - barHeight,
        width,
        barHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(width / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) =>
      accent != oldDelegate.accent ||
      levels != oldDelegate.levels ||
      left != oldDelegate.left ||
      stride != oldDelegate.stride ||
      height != oldDelegate.height;
}

import 'package:flutter/material.dart';

import '../globals.dart' show LoopMode;
import '../localization.dart';
import 'tooltip_labels.dart';

class PlaybackRepeatButton extends StatelessWidget {
  const PlaybackRepeatButton({
    super.key,
    required this.mode,
    required this.onPressed,
  });

  final LoopMode mode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final repeatTrack = mode == LoopMode.one;
    return IconButton(
      icon: Icon(
        repeatTrack ? Icons.repeat_one : Icons.repeat,
        color: repeatTrack ? Colors.redAccent : Colors.white54,
        size: 24,
      ),
      isSelected: repeatTrack,
      tooltip: tr(repeatTrack ? 'repeat_track' : 'repeat_queue'),
      onPressed: onPressed,
    ).keepTooltipLabel();
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Lets inline controls receive Space without also toggling playback.
class PlaybackShortcutScope extends InheritedWidget {
  const PlaybackShortcutScope({super.key, required super.child});

  @override
  bool updateShouldNotify(PlaybackShortcutScope oldWidget) => false;
}

/// Reserves Space for playback outside text fields and scoped controls.
KeyEventResult handlePlaybackSpace(
  KeyEvent event, {
  required VoidCallback onToggle,
}) {
  if (event.logicalKey != LogicalKeyboardKey.space ||
      (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
    return KeyEventResult.ignored;
  }
  final context = FocusManager.instance.primaryFocus?.context;
  if (context != null &&
      (context.widget is EditableText ||
          context.findAncestorWidgetOfExactType<EditableText>() != null ||
          context.getInheritedWidgetOfExactType<PlaybackShortcutScope>() !=
              null ||
          ModalRoute.of(context) is PopupRoute)) {
    return KeyEventResult.ignored;
  }
  // Holding Space must neither toggle playback again nor activate a row.
  if (event is KeyDownEvent) onToggle();
  return KeyEventResult.handled;
}

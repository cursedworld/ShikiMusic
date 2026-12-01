import 'package:flutter/material.dart';

/// Flutter 3.41 removes tooltip semantics along with the visual tooltip.
/// Keep the name available to assistive technology when tooltips are hidden
/// (https://github.com/flutter/flutter/issues/189062).
extension TooltipLabel on Widget {
  Widget keepTooltipLabel() => _TooltipLabel(child: this);
}

class _TooltipLabel extends StatelessWidget {
  const _TooltipLabel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (TooltipVisibility.of(context)) return child;
    final localizations = MaterialLocalizations.of(context);
    final message = switch (child) {
      Tooltip(:final message, :final richMessage, :final excludeFromSemantics)
          when !(excludeFromSemantics ??
              TooltipTheme.of(context).excludeFromSemantics ??
              false) =>
        message ?? richMessage?.toPlainText(),
      BackButton() => localizations.backButtonTooltip,
      CloseButton() => localizations.closeButtonTooltip,
      DrawerButton() => localizations.openAppDrawerTooltip,
      IconButton(:final tooltip) => tooltip,
      PopupMenuButton<Object?>(:final tooltip) =>
        tooltip ?? localizations.showMenuTooltip,
      _ => null,
    };
    return message == null || message.isEmpty
        ? child
        : MergeSemantics(
            child: Semantics(tooltip: message, child: child),
          );
  }
}

/// Mirrors the default leading button on pages without a drawer.
Widget? labeledRouteBackButton(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route?.impliesAppBarDismissal != true) return null;
  final button = route is PageRoute && route.fullscreenDialog
      ? const CloseButton()
      : const BackButton();
  return button.keepTooltipLabel();
}

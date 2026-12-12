import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// App navigation shortcuts remain scoped to the current page's focus tree.
class WindowsSeriesNavigation extends StatelessWidget {
  const WindowsSeriesNavigation({
    super.key,
    required this.child,
    this.onFind,
    this.onBack,
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback? onFind;
  final VoidCallback? onBack;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final find = onFind;
    final back = onBack;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.keyF,
          control: true,
          includeRepeats: false,
        ): ?find,
        const SingleActivator(
          LogicalKeyboardKey.arrowLeft,
          alt: true,
          includeRepeats: false,
        ): ?back,
      },
      child: autofocus
          ? Focus(autofocus: true, skipTraversal: true, child: child)
          : child,
    );
  }
}

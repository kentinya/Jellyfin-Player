import 'package:flutter/material.dart';

/// Slide the incoming page above the live outgoing page. Playback routes use
/// their own transition-free route so the native video surface isn't moved.
Future<T?> pushDesktopPage<T>(BuildContext context, WidgetBuilder page) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Navigator.of(context).push<T>(PageRouteBuilder<T>(
    allowSnapshotting: false,
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
    reverseTransitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
    pageBuilder: (context, _, __) => page(context),
    transitionsBuilder: (context, animation, _, child) {
      if (reduceMotion) return child;
      final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return ClipRect(
        child: FadeTransition(
          key: const ValueKey('desktop-page-transition'),
          opacity: progress,
          child: SlideTransition(
            position: progress.drive(
              Tween(begin: const Offset(.028, 0), end: Offset.zero),
            ),
            textDirection: Directionality.of(context),
            child: child,
          ),
        ),
      );
    },
  ));
}

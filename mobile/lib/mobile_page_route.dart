import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

/// Keep the old page fully painted under the incoming slide. In particular,
/// don't use Android's default outgoing fade or snapshot for settings pages.
Future<T?> pushMobilePage<T>(BuildContext context, WidgetBuilder page) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Navigator.of(context).push<T>(PageRouteBuilder<T>(
    allowSnapshotting: false,
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
    reverseTransitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
    pageBuilder: (context, _, __) => page(context),
    transitionsBuilder: (context, animation, _, child) {
      if (reduceMotion) return child;
      final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return ClipRect(
        child: FadeTransition(
          key: const ValueKey('mobile-page-transition'),
          opacity: progress,
          child: SlideTransition(
            position: progress.drive(
              Tween(begin: const Offset(.035, 0), end: Offset.zero),
            ),
            textDirection: Directionality.of(context),
            child: child,
          ),
        ),
      );
    },
  ));
}

Future<void> pushMobileMediaDetails(
  BuildContext context, {
  required String title,
  required WidgetBuilder details,
}) =>
    pushMobilePage<void>(
      context,
      (page) => Scaffold(
        appBar: cinemaPageBar(page, title),
        body: SafeArea(top: false, child: Builder(builder: details)),
      ),
    );

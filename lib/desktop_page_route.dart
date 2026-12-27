import 'dart:async';

import 'package:flutter/material.dart';

/// Slide a static page over the outgoing page without snapshotting it.
Future<T?> pushDesktopPage<T>(BuildContext context, WidgetBuilder page,
    {bool mediaDetail = false}) async {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final navigator = Navigator.of(context);
  if (mediaDetail) {
    final route = DesktopDetailRoute<T>(page: page, reduceMotion: reduceMotion);
    final result = await navigator.push(route);
    await route.completed;
    return result;
  }
  final route = PageRouteBuilder<T>(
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
            child: RepaintBoundary(child: child),
          ),
        ),
      );
    },
  );
  return navigator.push(route);
}

class DesktopDetailRoute<T> extends PageRouteBuilder<T> {
  DesktopDetailRoute({required WidgetBuilder page, required bool reduceMotion})
      : super(
          allowSnapshotting: false,
          pageBuilder: (context, _, __) => page(context),
          transitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 210),
          reverseTransitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 185),
          transitionsBuilder: (_, animation, __, child) => reduceMotion
              ? child
              : AnimatedBuilder(
                  animation: animation,
                  child: RepaintBoundary(child: child),
                  builder: (_, child) => DesktopSlideReveal(
                    progress: animation.value,
                    slideKey: const ValueKey('desktop-detail-route-slide'),
                    child: child!,
                  ),
                ),
        );

  // The public ModalRoute animation reports completed during offstage layout.
  Future<bool> waitForEntrance() => waitForDesktopRouteEntrance(controller);
}

Future<bool> waitForDesktopRouteEntrance(Animation<double>? animation) async {
  if (animation == null || animation.isCompleted) return true;
  if (animation.status != AnimationStatus.forward) return false;
  final settled = Completer<bool>();
  void onStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward) return;
    animation.removeStatusListener(onStatus);
    settled.complete(status == AnimationStatus.completed);
  }

  animation.addStatusListener(onStatus);
  return settled.future;
}

/// Translate one opaque paint layer under a fixed viewport clip. This avoids
/// a per-frame changing clip, a full-screen opacity layer, or a snapshot.
class DesktopSlideReveal extends StatelessWidget {
  const DesktopSlideReveal({
    super.key,
    required this.progress,
    required this.child,
    this.slideKey,
  });

  final double progress;
  final Widget child;
  final Key? slideKey;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: FractionalTranslation(
          key: slideKey,
          translation: Offset(1 - Curves.easeInOut.transform(progress), 0),
          child: child,
        ),
      );
}

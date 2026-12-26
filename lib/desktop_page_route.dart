import 'package:flutter/material.dart';

/// Slide a static page over the outgoing page without snapshotting it.
Future<T?> pushDesktopPage<T>(BuildContext context, WidgetBuilder page,
    {bool mediaDetail = false}) async {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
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
      if (mediaDetail) {
        return AnimatedBuilder(
          animation: progress,
          child: RepaintBoundary(child: child),
          builder: (_, child) =>
              DesktopSlideReveal(progress: progress.value, child: child!),
        );
      }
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
  );
  final result = await Navigator.of(context).push<T>(route);
  if (mediaDetail) await route.completed;
  return result;
}

/// Reveal an opaque, independently painted page with a short slide. The edge
/// travels across the viewport, but the entire artwork/text does not.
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
        clipper: _RevealEdge(progress, View.of(context).devicePixelRatio),
        child: FractionalTranslation(
          key: slideKey,
          translation: Offset((1 - progress) * .09, 0),
          child: child,
        ),
      );
}

class _RevealEdge extends CustomClipper<Rect> {
  const _RevealEdge(this.progress, this.pixelRatio);
  final double progress, pixelRatio;

  @override
  Rect getClip(Size size) {
    final edge =
        ((1 - progress) * size.width * pixelRatio).round() / pixelRatio;
    return Rect.fromLTRB(
        edge.clamp(0.0, size.width), 0, size.width, size.height);
  }

  @override
  bool shouldReclip(_RevealEdge oldClipper) =>
      oldClipper.progress != progress || oldClipper.pixelRatio != pixelRatio;
}

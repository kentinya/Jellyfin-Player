import 'package:flutter/foundation.dart' show defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'desktop_page_route.dart';

Future<T?> pushVideoPlayback<T>(
    BuildContext context, WidgetBuilder builder) async {
  final route = VideoPlaybackRoute<T>(
    builder: builder,
    reduceMotion: defaultTargetPlatform == TargetPlatform.windows ||
        MediaQuery.disableAnimationsOf(context),
  );
  final result = await Navigator.of(context).push(route);
  // Don't reload the home shelf or media details under the sliding page.
  await route.completed;
  // Network reporting may still be running, but must not delay the transition.
  await route._returnSave;
  return result;
}

/// Slide only the covered route. The live native surface attaches after
/// entrance and is hidden behind the opaque Flutter frame before returning.
class VideoPlaybackRoute<T> extends PageRouteBuilder<T> {
  VideoPlaybackRoute(
      {required WidgetBuilder builder, this.reduceMotion = false})
      : super(
          pageBuilder: (context, _, __) => builder(context),
          transitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
          reverseTransitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
          allowSnapshotting: false,
        );

  bool _coveredReturn = false;
  Future<void>? _returnSave;
  final bool reduceMotion;

  void allowCoveredReturn({Future<void>? saved}) {
    _returnSave = saved;
    _coveredReturn = true;
  }

  Future<bool> waitForEntrance() => waitForDesktopRouteEntrance(controller);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      reduceMotion
          ? child
          : AnimatedBuilder(
              animation: animation,
              child: RepaintBoundary(child: child),
              builder: (context, child) {
                final slide = animation.status == AnimationStatus.forward ||
                    _coveredReturn;
                return DesktopSlideReveal(
                  progress: slide ? animation.value : 1,
                  slideKey: const ValueKey('video-route-slide'),
                  child: child!,
                );
              },
            );
}

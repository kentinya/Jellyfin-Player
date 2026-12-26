import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<T?> pushVideoPlayback<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(context).push(VideoPlaybackRoute<T>(
      builder: builder,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    ));

/// Slide only the covered route. Never slide or snapshot an attached native
/// video surface: it attaches after entrance and detaches before return.
class VideoPlaybackRoute<T> extends PageRouteBuilder<T> {
  VideoPlaybackRoute(
      {required WidgetBuilder builder, bool reduceMotion = false})
      : super(
          pageBuilder: (context, _, __) => builder(context),
          transitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
          reverseTransitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
          allowSnapshotting: false,
        );

  bool _coveredReturn = false;

  void allowCoveredReturn() => _coveredReturn = true;

  Future<bool> waitForEntrance() async {
    // ModalRoute's public animation temporarily reports complete while the
    // first (offstage) layout runs. Wait on the actual route controller.
    final entrance = controller;
    if (entrance == null || entrance.isCompleted) return true;
    if (entrance.status != AnimationStatus.forward) return false;
    final finished = Completer<bool>();
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.forward) {
        finished.complete(status == AnimationStatus.completed);
        entrance.removeStatusListener(onStatus);
      }
    }

    entrance.addStatusListener(onStatus);
    return finished.future;
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      ClipRect(
        child: AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final slide =
                animation.status == AnimationStatus.forward || _coveredReturn;
            final offset = slide
                ? 1 - Curves.easeOutCubic.transform(animation.value)
                : 0.0;
            return FractionalTranslation(
              key: const ValueKey('video-route-slide'),
              translation: Offset(offset, 0),
              child: child,
            );
          },
        ),
      );
}

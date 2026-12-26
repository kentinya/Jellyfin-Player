import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<T?> pushVideoPlayback<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(context).push(VideoPlaybackRoute<T>(
      builder: builder,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    ));

/// Fade only the covered route. A live native video window must neither be
/// snapped nor passed through a Flutter opacity/transform layer.
class VideoPlaybackRoute<T> extends PageRouteBuilder<T> {
  VideoPlaybackRoute(
      {required WidgetBuilder builder, bool reduceMotion = false})
      : super(
          pageBuilder: (context, _, __) => builder(context),
          transitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
          reverseTransitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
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
      AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final fade =
              animation.status == AnimationStatus.forward || _coveredReturn;
          return Opacity(
            key: const ValueKey('video-route-opacity'),
            opacity: fade ? Curves.easeOutCubic.transform(animation.value) : 1,
            child: child,
          );
        },
      );
}

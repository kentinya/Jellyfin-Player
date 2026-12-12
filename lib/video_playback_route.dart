// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Keep the video surface at its final size. In particular, never snapshot
/// or animate the transparent Flutter layer over the Windows native surface.
class VideoPlaybackRoute<T> extends PageRouteBuilder<T> {
  VideoPlaybackRoute({required WidgetBuilder builder})
      : super(
          pageBuilder: (context, _, __) => builder(context),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          allowSnapshotting: false,
        );
}

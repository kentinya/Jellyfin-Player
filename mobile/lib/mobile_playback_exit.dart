import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_episode_autoplay.dart';

class MobilePlaybackExitResult {
  const MobilePlaybackExitResult(this.synchronized,
      {this.next, this.episodeTracks, this.continueFullscreen = false});

  /// Completes when the final report attempt has settled, not proof the
  /// server accepted it. The library can then safely re-read its data.
  final Future<void> synchronized;
  final JellyfinItem? next;
  final MobileEpisodeTracks? episodeTracks;
  final bool continueFullscreen;
}

/// Route-level back handling shared by Android's system Back and app bar Back.
class MobilePlaybackExit extends StatefulWidget {
  const MobilePlaybackExit({
    super.key,
    required this.finish,
    required this.child,
    this.intercept,
  });

  static const gracePeriod = Duration(milliseconds: 900);

  final Future<void> Function() finish;
  final Widget child;
  final bool Function()? intercept;

  @override
  State<MobilePlaybackExit> createState() => _MobilePlaybackExitState();
}

class _MobilePlaybackExitState extends State<MobilePlaybackExit> {
  bool _leaving = false;

  Future<void> _exit() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    final settled = Future<void>.sync(widget.finish).catchError((Object _) {});
    await settled.timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(MobilePlaybackExitResult(settled));
    } else if (mounted) {
      setState(() => _leaving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<MobilePlaybackExitResult>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && widget.intercept?.call() != true) unawaited(_exit());
        },
        child: AbsorbPointer(absorbing: _leaving, child: widget.child),
      );
}

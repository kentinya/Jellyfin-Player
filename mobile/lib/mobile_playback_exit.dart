import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_episode_autoplay.dart';
import 'mobile_decoder_choice.dart';

class MobilePlaybackExitResult {
  const MobilePlaybackExitResult(
    this.synchronized, {
    this.next,
    this.episodeTracks,
    this.decoderChoice,
    this.resumeAt,
    this.mediaSourceId,
  });

  /// Completes when the final report attempt has settled, not proof the
  /// server accepted it. The library can then safely re-read its data.
  final Future<void> synchronized;
  final JellyfinItem? next;
  final MobileEpisodeTracks? episodeTracks;
  final MobileDecoderChoice? decoderChoice;
  final Duration? resumeAt;
  final String? mediaSourceId;
}

/// Replaces the player inside the current route without revealing the library.
class MobileEpisodeHandoff extends InheritedWidget {
  const MobileEpisodeHandoff({
    super.key,
    required this.onSwitch,
    required super.child,
  });

  final bool Function(MobilePlaybackExitResult) onSwitch;

  static bool switchTo(BuildContext context, MobilePlaybackExitResult result) =>
      context
          .getInheritedWidgetOfExactType<MobileEpisodeHandoff>()
          ?.onSwitch(result) ??
      false;

  @override
  bool updateShouldNotify(MobileEpisodeHandoff oldWidget) => false;
}

/// Route-level back handling shared by Android's system Back and app bar Back.
class MobilePlaybackExit extends StatefulWidget {
  const MobilePlaybackExit({
    super.key,
    required this.finish,
    required this.child,
  });

  static const gracePeriod = Duration(milliseconds: 900);

  final Future<void> Function() finish;
  final Widget child;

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
          if (!didPop) unawaited(_exit());
        },
        child: AbsorbPointer(absorbing: _leaving, child: widget.child),
      );
}

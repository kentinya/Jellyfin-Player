import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Paint the Flutter curtain before and after the native resize.
Future<void> runCoveredFullscreenResize({
  required Future<void> Function() cover,
  required Future<void> Function() present,
  required Future<void> Function() resize,
  required Future<void> Function() reveal,
}) async {
  try {
    await cover();
    await present();
    await resize();
    await present();
  } finally {
    await reveal();
  }
}

/// Retain the artwork above the render surface until it can replace the
/// placeholder. Never animate or move the underlying video/desktop window.
class VideoPlaybackArtwork extends StatelessWidget {
  const VideoPlaybackArtwork({
    super.key,
    required this.visible,
    required this.image,
    this.fading = true,
    this.onRevealed,
    this.onCovered,
  });

  final bool visible;
  final ImageProvider image;
  final bool fading;
  final VoidCallback? onRevealed;
  final VoidCallback? onCovered;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedOpacity(
          duration: fading && !MediaQuery.disableAnimationsOf(context)
              ? const Duration(milliseconds: 150)
              : Duration.zero,
          opacity: visible ? 1 : 0,
          onEnd: visible ? onCovered : onRevealed,
          child: Stack(fit: StackFit.expand, children: [
            const DecoratedBox(
                decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF23232B), Color(0xFF101116)],
              ),
            )),
            Image(
              image: image,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
            const DecoratedBox(
                decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xBF101115),
                  Color(0x60101115),
                  Color(0xDB101115)
                ],
                stops: [0, .5, 1],
              ),
            )),
          ]),
        ),
      );
}

/// Mounted next to the title, not over the middle of the picture. No minimum
/// duration: an opening that finishes quickly never shows a loader.
class VideoPlaybackLoadingNotice extends StatefulWidget {
  const VideoPlaybackLoadingNotice({super.key});

  @override
  State<VideoPlaybackLoadingNotice> createState() =>
      _VideoPlaybackLoadingNoticeState();
}

class _VideoPlaybackLoadingNoticeState
    extends State<VideoPlaybackLoadingNotice> {
  bool _show = false;
  late final Timer _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _delay.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_show
      ? const SizedBox.shrink()
      : Semantics(
          liveRegion: true,
          label: '正在准备播放',
          child: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: ExcludeSemantics(
              child: SizedBox.square(
                dimension: 12,
                child: MediaQuery.disableAnimationsOf(context)
                    ? const Icon(Icons.hourglass_empty, size: 12)
                    : const CircularProgressIndicator(
                        strokeWidth: 1.6, color: Colors.white70),
              ),
            ),
          ),
        );
}

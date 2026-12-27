import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

/// Windows holds the loading artwork still until the first frame is ready.
bool usePlaybackArtworkWipe(BuildContext context) =>
    defaultTargetPlatform != TargetPlatform.windows &&
    !MediaQuery.disableAnimationsOf(context);

/// Retain the artwork above the render surface until it can replace the
/// placeholder. Wipe the artwork away without moving or dimming the video.
class VideoPlaybackArtwork extends StatelessWidget {
  const VideoPlaybackArtwork({
    super.key,
    required this.visible,
    required this.image,
    this.animate = true,
    this.onRevealed,
    this.onCovered,
  });

  final bool visible;
  final ImageProvider image;
  final bool animate;
  final VoidCallback? onRevealed;
  final VoidCallback? onCovered;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: TweenAnimationBuilder<double>(
          duration: animate && usePlaybackArtworkWipe(context)
              ? const Duration(milliseconds: 170)
              : Duration.zero,
          tween: Tween(end: visible ? 1.0 : 0.0),
          curve: Curves.easeInOutCubic,
          onEnd: visible ? onCovered : onRevealed,
          builder: (_, fraction, child) => ClipRect(
            key: const ValueKey('video-artwork-wipe'),
            clipper: _ArtworkClip(fraction),
            child: child,
          ),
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

class _ArtworkClip extends CustomClipper<Rect> {
  const _ArtworkClip(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(size.width * (1 - fraction), 0, size.width, size.height);

  @override
  bool shouldReclip(_ArtworkClip oldClipper) => oldClipper.fraction != fraction;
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

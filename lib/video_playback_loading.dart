import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// A short wait gets no UI at all. This timer controls the notice only, never
/// the actual start of playback. Removing the notice cancels the timer.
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
    _delay = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _delay.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return IgnorePointer(
      child: Center(
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: Color(0xD9101117),
            border: Border.fromBorderSide(BorderSide(color: Color(0x33FFFFFF))),
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Semantics(
              liveRegion: true,
              child: const Text(
                '正在准备播放',
                style: TextStyle(
                  fontSize: 14,
                  color: Color(0xDFFFFFFF),
                  letterSpacing: .4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

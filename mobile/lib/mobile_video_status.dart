import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

/// Exactly one playback status is shown even if a decoder and network retry
/// overlap during startup. This must not block the player's Back button.
class MobileVideoStatus extends StatelessWidget {
  const MobileVideoStatus({
    super.key,
    required this.error,
    required this.loading,
    required this.hasSource,
    required this.recovering,
    required this.reconnecting,
    required this.connectionTakingLong,
    this.onStartupBackdrop = false,
    this.switchingEpisode = false,
  });

  final bool loading, hasSource, recovering, reconnecting;
  final bool connectionTakingLong;
  final bool onStartupBackdrop;
  final bool switchingEpisode;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final tint = palette.surface.withValues(alpha: .94);
    final problem = error;
    final status = reconnecting
        ? connectionTakingLong
            ? '网络仍未恢复，可返回重开'
            : '连接恢复中…'
        : recovering
            ? '正在恢复播放…'
            : loading
                ? switchingEpisode
                    ? '正在切换剧集…'
                    : hasSource
                        ? '正在加载视频…'
                        : '正在获取片源…'
                : null;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (problem != null)
            Center(
              child: Container(
                margin: const EdgeInsets.all(24),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(problem,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.foreground)),
              ),
            )
          else if (status != null)
            Center(
              child: onStartupBackdrop
                  ? Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xffeff5ff),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .5,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 8)
                          ],
                        ),
                      ),
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Text(status,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.foreground)),
                      ),
                    ),
            ),
        ],
      ),
    );
  }
}

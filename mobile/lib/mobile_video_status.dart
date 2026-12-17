import 'package:flutter/material.dart';

/// Exactly one playback status is shown even if a decoder and network retry
/// overlap during startup. This must not block the player's Back button.
class MobileVideoStatus extends StatelessWidget {
  const MobileVideoStatus({
    super.key,
    required this.hidePicture,
    required this.error,
    required this.loading,
    required this.hasSource,
    required this.recovering,
    required this.reconnecting,
    required this.connectionTakingLong,
  });

  final bool hidePicture, loading, hasSource, recovering, reconnecting;
  final bool connectionTakingLong;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final problem = error;
    final status = reconnecting
        ? connectionTakingLong
              ? '网络仍未恢复，可返回重开'
              : '连接恢复中…'
        : recovering
        ? '正在恢复播放…'
        : loading
        ? hasSource
              ? '正在加载视频…'
              : '正在获取片源…'
        : null;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hidePicture) const ColoredBox(color: Colors.black),
          if (problem != null)
            Center(
              child: Container(
                margin: const EdgeInsets.all(24),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(problem, textAlign: TextAlign.center),
              ),
            )
          else if (status != null)
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(status, textAlign: TextAlign.center),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

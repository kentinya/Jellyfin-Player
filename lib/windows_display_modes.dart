import 'package:cinema_window/cinema_window.dart';
// Keep the Material API compatible with both Flutter SDK versions.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'playback_probe.dart';
import 'video_refresh_match.dart';

class WindowsDisplayModes {
  final int width;
  final int height;
  final int currentHz;
  final List<int> otherHz;
  final double? signalHz;

  const WindowsDisplayModes._(
      this.width, this.height, this.currentHz, this.otherHz, this.signalHz);

  static WindowsDisplayModes? fromNative(Map<String, Object?>? data) {
    final width = data?['width'];
    final height = data?['height'];
    final current = data?['currentHz'];
    final other = data?['otherHz'];
    if (width is! int ||
        width <= 0 ||
        height is! int ||
        height <= 0 ||
        current is! int ||
        current <= 1 ||
        other is! List) {
      return null;
    }
    final rates = <int>{};
    for (final hz in other) {
      if (hz is! int || hz <= 1) return null;
      if (hz != current) rates.add(hz);
    }
    final numerator = data?['rateNumerator'];
    final denominator = data?['rateDenominator'];
    final hz = numerator is int &&
            numerator > 0 &&
            denominator is int &&
            denominator > 0
        ? numerator / denominator
        : null;
    return WindowsDisplayModes._(
        width,
        height,
        current,
        List.unmodifiable(rates.toList()..sort()),
        hz != null && hz.isFinite && hz > 1 ? hz : null);
  }
}

/// Reads only when the user asks. No hot-plug listeners or polling are needed:
/// the result is explicitly a snapshot, not an always-current status line.
class WindowsDisplayModesReadout extends StatefulWidget {
  final PlaybackProbe probe;

  const WindowsDisplayModesReadout({
    super.key,
    this.probe = const PlaybackProbe({}),
  });

  @override
  State<WindowsDisplayModesReadout> createState() =>
      _WindowsDisplayModesReadoutState();
}

class _WindowsDisplayModesReadoutState
    extends State<WindowsDisplayModesReadout> {
  WindowsDisplayModes? snapshot;
  bool reading = false;
  bool attempted = false;

  Future<void> _read() async {
    setState(() {
      attempted = true;
      reading = true;
      snapshot = null;
    });
    WindowsDisplayModes? result;
    try {
      result =
          WindowsDisplayModes.fromNative(await CinemaWindow.readDisplayModes());
    } on PlatformException {
      // The window or target may have disappeared while moving between screens.
    } on MissingPluginException {
      // Older runners and test hosts need not implement display diagnostics.
    }
    if (!mounted) return;
    setState(() {
      snapshot = result;
      reading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = snapshot;
    final signalHz = value?.signalHz;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: reading ? null : _read,
          icon: const Icon(Icons.monitor_outlined, size: 18),
          label: Text(reading
              ? '正在读取…'
              : attempted
                  ? '重新读取当前屏幕模式'
                  : '读取当前屏幕模式'),
        ),
        if (value != null) ...[
          Text('读取时：${value.width} × ${value.height} · ${value.currentHz} Hz'),
          if (signalHz == null)
            const Text('Windows 输出模式时序：未读取')
          else ...[
            Text('Windows 输出模式时序：${signalHz.toStringAsFixed(3)} Hz'),
            Text(
                '此模式与视频：${VideoRefreshMatch.describe(widget.probe, refreshHz: signalHz)}'),
          ],
          Text(value.otherHz.isEmpty
              ? '未枚举到同分辨率的其他刷新率'
              : '同分辨率的其他标称档位：${value.otherHz.map((hz) => "$hz Hz").join("、")}'),
          const Text('候选列表是整数标称档；小数读数来自当前输出模式，不是信号实测。换屏后请重新读取。'),
        ] else if (attempted && !reading)
          const Text('暂未读取到当前屏幕模式，可重新读取。'),
      ],
    );
  }
}

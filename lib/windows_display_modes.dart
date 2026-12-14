import 'dart:async';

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
  bool trialCommand = false;
  String? trialStatus;
  Timer? trialTimer;
  int trialGeneration = 0;
  double? appliedHz;

  bool get trialActive => trialStatus == 'active' || trialStatus == 'restoring';

  Future<String> _trialCall(Future<String?> Function() call) async {
    try {
      return await call() ?? 'unavailable';
    } on PlatformException {
      return 'unavailable';
    } on MissingPluginException {
      return 'unavailable';
    }
  }

  void _updateTrial(String status) {
    if (!mounted) return;
    setState(() {
      trialCommand = false;
      trialStatus = status;
      if (status != 'active') appliedHz = null;
    });
    if (trialActive) {
      trialTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_pollTrial()),
      );
    } else {
      trialTimer?.cancel();
      trialTimer = null;
      if (status == 'restored' || status == 'changed_elsewhere') {
        unawaited(_read());
      }
    }
  }

  Future<void> _pollTrial() async {
    if (trialCommand || !trialActive) return;
    trialCommand = true;
    final status = await _trialCall(CinemaWindow.displayTrialStatus);
    _updateTrial(status);
  }

  Future<void> _tryRate(WindowsDisplayModes value, int rate) async {
    if (trialCommand || trialActive) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('试切到 $rate Hz 标称档？'),
        content: const Text('画面可能短暂变黑，HDMI 音频也可能中断。只在单屏 SDR 条件下尝试，'
            '约 12 秒后自动恢复，不保存到系统设置。黑屏时请先等待，不必确认。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始试切'),
          ),
        ],
      ),
    );
    if (!mounted ||
        approved != true ||
        trialCommand ||
        trialActive ||
        snapshot != value) {
      return;
    }
    final generation = ++trialGeneration;
    setState(() => trialCommand = true);
    final status = await _trialCall(() => CinemaWindow.beginDisplayTrial(
          width: value.width,
          height: value.height,
          currentHz: value.currentHz,
          targetHz: rate,
        ));
    if (!mounted && (status == 'active' || status == 'restoring')) {
      await _trialCall(CinemaWindow.restoreDisplayTrial);
      return;
    }
    _updateTrial(status);
    if (status != 'active') return;
    // Keep the baseline snapshot separate, and never label the requested
    // integer as the actual trial timing. Ignore a read from an ended trial.
    final actual = await _readNative();
    if (!mounted ||
        generation != trialGeneration ||
        trialStatus != 'active' ||
        actual == null ||
        actual.currentHz != rate ||
        actual.width != value.width ||
        actual.height != value.height) {
      return;
    }
    setState(() => appliedHz = actual.signalHz);
  }

  Future<void> _restoreTrial() async {
    if (trialCommand) return;
    setState(() => trialCommand = true);
    _updateTrial(await _trialCall(CinemaWindow.restoreDisplayTrial));
  }

  String? get _trialLabel => switch (trialStatus) {
        'active' => '试切中，约 12 秒后恢复原模式。',
        'restoring' => '正在恢复原模式…',
        'restored' => '已恢复并核对原模式。',
        'unsupported' => '未切换：只支持已保存原模式的单屏 SDR，且原刷新率必须是可确认的整数档。',
        'switch_failed' => '试切未成功，原模式已核对。',
        'changed_elsewhere' => '屏幕模式已由其他操作改变，未覆盖该设置。',
        'restore_failed' => '无法确认已恢复。可重试，或到 Windows「高级显示」手动恢复。',
        'busy' => '已有试切在进行，请等待恢复。',
        'unavailable' => '未收到试切状态；请等待自动恢复，必要时在 Windows「高级显示」核对。',
        _ => null,
      };

  @override
  void dispose() {
    trialTimer?.cancel();
    if (trialActive) unawaited(_trialCall(CinemaWindow.restoreDisplayTrial));
    super.dispose();
  }

  Future<void> _read() async {
    setState(() {
      attempted = true;
      reading = true;
      snapshot = null;
    });
    final result = await _readNative();
    if (!mounted) return;
    setState(() {
      snapshot = result;
      reading = false;
    });
  }

  Future<WindowsDisplayModes?> _readNative() async {
    try {
      return WindowsDisplayModes.fromNative(
          await CinemaWindow.readDisplayModes());
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = snapshot;
    final signalHz = value?.signalHz;
    final trialLabel = _trialLabel;
    final applied = appliedHz;
    final canTrial = value != null &&
        signalHz == value.currentHz &&
        value.otherHz.isNotEmpty &&
        trialStatus != 'restore_failed' &&
        !trialActive;
    final suggested = canTrial && signalHz != null
        ? VideoRefreshMatch.suggestNominalTrial(widget.probe,
            currentHz: signalHz, nominalModes: value.otherHz)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: reading || trialActive || trialCommand ? null : _read,
          icon: const Icon(Icons.monitor_outlined, size: 18),
          label: Text(reading
              ? '正在读取…'
              : attempted
                  ? '重新读取当前屏幕模式'
                  : '读取当前屏幕模式'),
        ),
        if (value != null) ...[
          Text(
              '${trialActive ? '试切前' : '读取时'}：${value.width} × ${value.height} · ${value.currentHz} Hz'),
          if (signalHz == null)
            const Text('Windows 输出模式时序：未读取')
          else ...[
            Text(
                '${trialActive ? '试切前' : 'Windows'} 输出模式时序：${signalHz.toStringAsFixed(3)} Hz'),
            Text(
                '${trialActive ? '试切前模式' : '此模式'}与视频：${VideoRefreshMatch.describe(widget.probe, refreshHz: signalHz)}'),
          ],
          Text(value.otherHz.isEmpty
              ? '未枚举到同分辨率的其他刷新率'
              : '同分辨率的其他标称档位：${value.otherHz.map((hz) => "$hz Hz").join("、")}'),
          const Text('候选列表是整数标称档；小数读数来自当前输出模式，不是信号实测。换屏后请重新读取。'),
          if (suggested != null) Text('建议试切 $suggested Hz 标称档（按影片帧率估算）'),
          if (canTrial)
            PopupMenuButton<int>(
              enabled: !trialCommand,
              tooltip: '试切刷新率',
              onSelected: (hz) => unawaited(_tryRate(value, hz)),
              itemBuilder: (context) => [
                for (final hz in value.otherHz)
                  PopupMenuItem(
                    value: hz,
                    child: Text('$hz Hz 标称档${hz == suggested ? ' · 建议' : ''}'),
                  ),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text('试切刷新率 ▾'),
              ),
            ),
        ] else if (attempted && !reading)
          const Text('暂未读取到当前屏幕模式，可重新读取。'),
        if (trialLabel != null) Text(trialLabel),
        if (trialStatus == 'active')
          Text(applied == null
              ? '试切后输出模式时序：未确认'
              : '试切后输出模式时序：${applied.toStringAsFixed(3)} Hz\n'
                  '试切后与视频：${VideoRefreshMatch.describe(widget.probe, refreshHz: applied)}'),
        if (trialActive || trialStatus == 'restore_failed')
          TextButton(
            onPressed: trialCommand ? null : _restoreTrial,
            child: Text(trialStatus == 'restore_failed' ? '重试恢复' : '立即恢复'),
          ),
      ],
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

import 'mobile_hdr_diagnostics.dart';
import 'mobile_player_panel.dart';
import 'mobile_playback_metrics.dart';

Future<void> showMobileDiagnostics(
  BuildContext context, {
  required Future<Map<String, String>> Function() read,
  MobilePlayerAnchor? anchor,
}) {
  final reading = read();
  return showMobilePlayerOverlay<void>(
    context,
    anchor: anchor,
    builder: (_) => MobileDiagnosticsPanel(
      reading: reading,
      readCounters:
          !kIsWeb && Platform.isAndroid ? MobilePlaybackCounters.read : null,
    ),
  );
}

class MobileDiagnosticsPanel extends StatefulWidget {
  const MobileDiagnosticsPanel({
    super.key,
    required this.reading,
    this.readCounters,
  });
  final Future<Map<String, String>> reading;
  final Future<MobilePlaybackCounters?> Function()? readCounters;

  @override
  State<MobileDiagnosticsPanel> createState() => _MobileDiagnosticsPanelState();
}

class _MobileDiagnosticsPanelState extends State<MobileDiagnosticsPanel> {
  int? _section;
  String? _copyFeedback;
  Timer? _metricsTimer;
  AppLifecycleListener? _lifecycle;
  MobilePlaybackCounters? _previous;
  Map<String, String> _metrics = const {};
  int _samplingEpoch = 0;

  @override
  void initState() {
    super.initState();
    if (widget.readCounters == null) return;
    _lifecycle = AppLifecycleListener(
      onResume: _startMetrics,
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _stopMetrics();
      },
    );
    _startMetrics();
  }

  void _startMetrics() {
    if (_metricsTimer != null) return;
    unawaited(_sample(_samplingEpoch));
  }

  void _stopMetrics() {
    _samplingEpoch++;
    _metricsTimer?.cancel();
    _metricsTimer = null;
    _previous = null;
  }

  @override
  void dispose() {
    _stopMetrics();
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _sample(int epoch) async {
    MobilePlaybackCounters? sample;
    try {
      sample = await widget.readCounters?.call();
    } catch (_) {
      // A diagnostics counter must not interfere with playback.
    }
    if (!mounted || epoch != _samplingEpoch) return;
    setState(() {
      _metrics = sample?.rows(_previous) ??
          const {
            'CPU（播放器进程）': '未报告',
            'GPU（整机）': '设备未开放',
            '接收网速（本应用）': '未报告',
          };
      _previous = sample;
    });
    _metricsTimer = Timer(const Duration(seconds: 1), () {
      unawaited(_sample(epoch));
    });
  }

  static const _sections = <String, List<String>>{
    '视频': [
      '播放器内核',
      '视频解码器',
      '协商的送流方式',
      '服务器请求的原因',
      '内核解码尺寸',
      '视频编码',
      '当前硬解',
      '当前渲染器',
      '渲染丢帧',
      '解码视频丢帧',
      '视频轨帧率',
      '播放速度',
    ],
    '音频': [
      '当前送入的音轨编码',
      '原片可选音轨（Jellyfin）',
      '播放器音频输出（mpv）',
      '播放器音频输出（Media3）',
      '当前音轨声道（Media3）',
      '当前音轨采样率（Media3）',
      '实际输出设备',
      '安卓已连接输出',
      '设备声明的压缩格式',
      '音频输出后端',
      'PCM 样本格式',
      'PCM 输出声道',
      'PCM 输出采样率',
      '码流载波采样率',
      '接收端解码',
      '音频编码',
      '音频输出格式',
      '音频输出声道',
      '音频输出采样率',
    ],
    '色彩': [
      'HDR10 原片试播',
      '原片动态范围（Jellyfin）',
      '链路观察',
      '解码后色彩（mpv）',
      '解码后色彩（MediaCodec）',
      '滤镜后色彩（mpv）',
      '渲染目标色彩（mpv）',
      '安卓视频表面',
      '当前屏幕支持的 HDR 格式',
      AndroidHdrDisplayCapabilities.luminanceField,
      'HDR 渲染目标峰值（mpv）',
      '屏幕实际输出',
    ],
    '缓存': [
      '视频缓存策略',
      '播放器前向缓存上限',
      '播放器缓存目标（Media3）',
      '前向缓存',
      '已缓冲播放时长（Media3）',
    ],
    '性能': ['CPU（播放器进程）', 'GPU（整机）', '接收网速（本应用）'],
  };
  CinemaGlassPalette get _palette => CinemaGlassPalette.of(context);

  @override
  Widget build(BuildContext context) {
    return MobilePlayerGlass(
      key: const ValueKey('mobile-diagnostics-panel'),
      child: DefaultTextStyle(
        style: Theme.of(context)
            .textTheme
            .bodyMedium!
            .copyWith(color: _palette.foreground),
        child: FutureBuilder<Map<String, String>>(
          future: widget.reading,
          builder: (context, snapshot) {
            final data = {...?snapshot.data, ..._metrics};
            final sections = _groups(data);
            final detail = _section;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(13, 2, 3, 0),
                  child: Row(children: [
                    if (detail == null) ...[
                      Icon(Icons.monitor_heart_outlined,
                          size: 18, color: _palette.accent),
                      const SizedBox(width: 8),
                    ] else
                      IconButton(
                        tooltip: '返回诊断概览',
                        icon: Icon(Icons.chevron_left_rounded,
                            color: _palette.foreground, size: 22),
                        onPressed: () => setState(() => _section = null),
                      ),
                    Expanded(
                      child: Text(detail == null ? '播放诊断' : '诊断详情',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                    if (detail != null &&
                        detail < sections.length &&
                        sections.keys.elementAt(detail) == '色彩' &&
                        sections['色彩']!.isNotEmpty)
                      IconButton(
                        tooltip: _copyFeedback ?? '复制色彩诊断',
                        icon: Icon(
                            switch (_copyFeedback) {
                              '色彩诊断已复制' => Icons.check_rounded,
                              '复制失败，可点此重试' => Icons.error_outline_rounded,
                              _ => Icons.copy_rounded,
                            },
                            size: 17,
                            color: _palette.accent),
                        onPressed: () => _copyColour(data),
                      ),
                    IconButton(
                      tooltip: '关闭播放诊断',
                      icon: Icon(Icons.close_rounded,
                          size: 19, color: _palette.muted),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ]),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    key: ValueKey(detail),
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 9),
                    child: snapshot.connectionState != ConnectionState.done
                        ? Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text('正在读取播放器状态…',
                                style: TextStyle(color: _palette.muted)),
                          )
                        : data.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text('当前没有可用的播放数据',
                                    style: TextStyle(color: _palette.muted)),
                              )
                            : detail == null
                                ? _overview(data)
                                : _details(sections, detail),
                  ),
                ),
                if (detail == null && data.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 5),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        key: const ValueKey('mobile-diagnostics-details'),
                        onPressed: () => setState(() => _section = 0),
                        icon: const Icon(Icons.tune_rounded, size: 15),
                        label: const Text('查看详情'),
                        style: TextButton.styleFrom(
                          foregroundColor: _palette.accent,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  static Map<String, Map<String, String>> _groups(Map<String, String> data) {
    final remaining = Map<String, String>.of(data);
    return {
      for (final section in _sections.entries)
        if (data['播放器内核'] != 'Media3 / ExoPlayer' ||
            section.value.any(data.containsKey))
          section.key: {
            for (final key in section.value)
              if (remaining.containsKey(key)) key: remaining.remove(key)!,
          },
      if (remaining.isNotEmpty) '其他': remaining,
    };
  }

  static String _value(Map<String, String> data, String key) {
    final value = data[key]?.trim();
    return value == null || value.isEmpty ? '未报告' : value;
  }

  static String _summary(Map<String, String> data, List<String> keys) {
    final values = keys
        .map((key) => _value(data, key))
        .where((value) => !const {'未报告', '未确认'}.contains(value))
        .toList();
    return values.isEmpty ? '未报告' : values.join(' · ');
  }

  Widget _overview(Map<String, String> data) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _badge(_value(data, '协商的送流方式'), highlighted: true),
              if (_value(data, '原片动态范围（Jellyfin）') != '未报告')
                _badge(_value(data, '原片动态范围（Jellyfin）')),
            ],
          ),
          const SizedBox(height: 8),
          _line('视频', _summary(data, ['内核解码尺寸', '视频编码'])),
          _line(
            '音频',
            _summary(
                data,
                data.containsKey('当前送入的音轨编码')
                    ? ['当前送入的音轨编码', '播放器音频输出（mpv）', '播放器音频输出（Media3）']
                    : ['音频编码', '音频输出声道']),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Divider(height: 1, thickness: 1, color: _palette.edge),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (data['播放器内核'] == 'Media3 / ExoPlayer') ...[
                if (data.containsKey('当前硬解')) _metric('解码', data['当前硬解']!),
                if (data.containsKey('已缓冲播放时长（Media3）'))
                  _metric('缓冲', data['已缓冲播放时长（Media3）']!),
                if (data.containsKey('解码视频丢帧'))
                  _metric('解码丢帧', data['解码视频丢帧']!),
              ] else ...[
                _metric('硬解', _value(data, '当前硬解')),
                _metric('已缓存', _value(data, '前向缓存')),
                _metric('渲染掉帧', _value(data, '渲染丢帧')),
              ],
            ],
          ),
          if (_metrics.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final metric in _metrics.entries)
              _line(metric.key, metric.value),
          ],
        ],
      );

  Future<void> _copyColour(Map<String, String> data) async {
    try {
      await Clipboard.setData(
          ClipboardData(text: MobileHdrDiagnostics.copyText(data)));
      if (mounted) setState(() => _copyFeedback = '色彩诊断已复制');
    } catch (_) {
      if (mounted) setState(() => _copyFeedback = '复制失败，可点此重试');
    }
  }

  Widget _details(Map<String, Map<String, String>> sections, int index) {
    final entries = sections.entries.toList();
    final selected = entries[index.clamp(0, entries.length - 1)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 5,
          runSpacing: 4,
          children: [
            for (final (i, section) in entries.indexed)
              TextButton(
                onPressed: () => setState(() {
                  _section = i;
                  _copyFeedback = null;
                }),
                style: TextButton.styleFrom(
                  backgroundColor: i == index
                      ? _palette.accent.withValues(alpha: .16)
                      : _palette.selection,
                  foregroundColor:
                      i == index ? _palette.accent : _palette.muted,
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(section.key),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (selected.value.isEmpty)
          Text('未报告', style: TextStyle(color: _palette.muted)),
        for (final field in selected.value.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(field.key,
                    style: TextStyle(fontSize: 11, color: _palette.muted)),
                const SizedBox(height: 2),
                Text(field.value, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _badge(String text, {bool highlighted = false}) => DecoratedBox(
        decoration: BoxDecoration(
          color: highlighted
              ? _palette.accent.withValues(alpha: .16)
              : _palette.selection,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(text,
              style: TextStyle(
                  color: highlighted ? _palette.accent : _palette.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
        ),
      );

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: _palette.muted, fontSize: 12)),
            const SizedBox(width: 10),
            Expanded(
                child: Text(value,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600))),
          ],
        ),
      );

  Widget _metric(String label, String data) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(data,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700)),
              Text(label,
                  style: TextStyle(fontSize: 11, color: _palette.muted)),
            ],
          ),
        ),
      );
}

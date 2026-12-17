import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

Future<void> showMobileDiagnostics(
  BuildContext context, {
  required Future<Map<String, String>> Function() read,
}) {
  final reading = read();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 150),
    transitionBuilder: (_, animation, __, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (route, _, __) {
      final size = MediaQuery.sizeOf(route);
      final side = size.width >= 720 || size.width > size.height;
      return SafeArea(
        minimum: const EdgeInsets.all(14),
        child: Padding(
          padding: side
              ? const EdgeInsets.only(right: 6)
              : const EdgeInsets.only(bottom: 6),
          child: Align(
            alignment: side ? Alignment.centerRight : Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: side ? 334 : 430,
                maxHeight: size.height * (side ? .83 : .66),
              ),
              child: MobileDiagnosticsPanel(reading: reading),
            ),
          ),
        ),
      );
    },
  );
}

class MobileDiagnosticsPanel extends StatefulWidget {
  const MobileDiagnosticsPanel({super.key, required this.reading});
  final Future<Map<String, String>> reading;

  @override
  State<MobileDiagnosticsPanel> createState() => _MobileDiagnosticsPanelState();
}

class _MobileDiagnosticsPanelState extends State<MobileDiagnosticsPanel> {
  int? _section;

  static const _sections = <String, List<String>>{
    '视频': [
      '协商的送流方式',
      '服务器请求的原因',
      '内核解码尺寸',
      '视频编码',
      '当前硬解',
      '当前渲染器',
      '渲染丢帧',
      '播放速度',
    ],
    '音频': ['音频编码', '音频输出格式', '音频输出声道', '音频输出采样率'],
    '色彩': [
      '原片动态范围（Jellyfin）',
      '解码后色彩（mpv）',
      '渲染目标色彩（mpv）',
      '当前屏幕支持的 HDR 格式',
      '屏幕实际输出',
    ],
    '缓存': ['视频缓存策略', '播放器前向缓存上限', '前向缓存'],
  };
  static const _muted = Color(0xffc7cfda);
  static const _accent = Color(0xff9adcf0);

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    const radius = BorderRadius.all(Radius.circular(17));
    final card = Material(
      key: const ValueKey('mobile-diagnostics-panel'),
      color: highContrast ? const Color(0xff131821) : const Color(0xcb131821),
      borderRadius: radius,
      child: DefaultTextStyle(
        style: Theme.of(context)
            .textTheme
            .bodyMedium!
            .copyWith(color: Colors.white),
        child: FutureBuilder<Map<String, String>>(
          future: widget.reading,
          builder: (context, snapshot) {
            final data = snapshot.data ?? const <String, String>{};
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
                      const Icon(Icons.monitor_heart_outlined,
                          size: 18, color: _accent),
                      const SizedBox(width: 8),
                    ] else
                      IconButton(
                        tooltip: '返回诊断概览',
                        icon: const Icon(Icons.chevron_left_rounded,
                            color: Colors.white, size: 22),
                        onPressed: () => setState(() => _section = null),
                      ),
                    Expanded(
                      child: Text(detail == null ? '播放诊断' : '诊断详情',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      tooltip: '关闭播放诊断',
                      icon: const Icon(Icons.close_rounded,
                          size: 19, color: _muted),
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
                        ? const Padding(
                            padding: EdgeInsets.all(10),
                            child: Text('正在读取播放器状态…',
                                style: TextStyle(color: _muted)),
                          )
                        : data.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(10),
                                child: Text('当前没有可用的播放数据',
                                    style: TextStyle(color: _muted)),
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
                          foregroundColor: _accent,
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
    return ClipRRect(
      borderRadius: radius,
      child: highContrast
          ? card
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: card,
            ),
    );
  }

  static Map<String, Map<String, String>> _groups(Map<String, String> data) {
    final remaining = Map<String, String>.of(data);
    return {
      for (final section in _sections.entries)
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
          _line('音频', _summary(data, ['音频编码', '音频输出声道'])),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 7),
            child: Divider(height: 1, thickness: 1, color: Color(0x2bffffff)),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _metric('硬解', _value(data, '当前硬解')),
              _metric('已缓存', _value(data, '前向缓存')),
              _metric('渲染掉帧', _value(data, '渲染丢帧')),
            ],
          ),
        ],
      );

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
                onPressed: () => setState(() => _section = i),
                style: TextButton.styleFrom(
                  backgroundColor: i == index
                      ? const Color(0x359adcf0)
                      : const Color(0x1fdeeaff),
                  foregroundColor: i == index ? _accent : _muted,
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(section.key),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (selected.value.isEmpty)
          const Text('未报告', style: TextStyle(color: _muted)),
        for (final field in selected.value.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(field.key,
                    style: const TextStyle(fontSize: 11, color: _muted)),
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
          color:
              highlighted ? const Color(0x359adcf0) : const Color(0x1de6efff),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(text,
              style: TextStyle(
                  color: highlighted ? _accent : _muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
        ),
      );

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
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
              Text(label, style: const TextStyle(fontSize: 11, color: _muted)),
            ],
          ),
        ),
      );
}

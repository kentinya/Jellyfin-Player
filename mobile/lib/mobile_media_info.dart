import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

/// Metadata for the chosen original edition, never the player's live output.
class MobileMediaInfoPanel extends StatelessWidget {
  const MobileMediaInfoPanel({
    super.key,
    required this.plan,
    this.heading = '当前片源 · Jellyfin 元数据',
  });
  final PlaybackPlan? plan;
  final String heading;

  static const _unknown = '未报告';
  static final _safeField = RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ._+(),-]{0,47}$');

  static String _field(String? raw, {bool uppercase = false}) {
    final value = raw?.trim();
    if (value == null || !_safeField.hasMatch(value)) return _unknown;
    return uppercase ? value.toUpperCase() : value;
  }

  static String _number(int? value, String unit) =>
      value != null && value > 0 ? '$value$unit' : _unknown;

  static String _rate(int? value) => value != null && value > 0
      ? '${(value / 1000000).toStringAsFixed(2)} Mbps'
      : _unknown;

  static String _resolution(MediaTrackInfo t) => (t.width ?? 0) > 0 &&
          (t.height ?? 0) > 0
      ? '${t.width} × ${t.height}'
      : _unknown;

  static String _fps(double? fps) => fps != null && fps.isFinite && fps > 0
      ? '${fps.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} fps'
      : _unknown;

  @override
  Widget build(BuildContext context) {
    final chosen = plan;
    final tracks = chosen?.tracks ?? const <MediaTrackInfo>[];
    final video = tracks.where((t) => t.type == 'Video').toList();
    final audio = tracks.where((t) => t.type == 'Audio').toList();
    final subtitles = tracks.where((t) => t.type == 'Subtitle').toList();
    final indexed = {for (final t in subtitles) if (t.index != null) t.index};
    final extraSubtitles = (chosen?.externalSubtitles ?? const <ExternalSubtitle>[])
        .where((subtitle) => subtitle.index == null || !indexed.contains(subtitle.index))
        .toList();
    return ListView(
      key: const ValueKey('mobile-media-info-list'),
      primary: false,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 13),
      children: [
        Text(heading,
            style: Theme.of(context).textTheme.bodySmall),
        if (chosen == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text('暂无当前片源信息'),
          )
        else ...[
          _section(context, '封装', [
            ('格式', _field(chosen.container, uppercase: true)),
            ('总码率', _rate(chosen.bitrate)),
          ]),
          _heading(context, '视频（${video.length}）'),
          if (video.isEmpty) const Text('服务器未报告视频轨'),
          for (final (i, t) in video.indexed)
            _section(context, '视频轨 ${i + 1}', [
              ('编码', _field(t.codec, uppercase: true)),
              ('编码配置', _field(t.profile)),
              ('分辨率', _resolution(t)),
              ('帧率', _fps(t.frameRate)),
              ('位深', _number(t.bitDepth, ' bit')),
              ('动态范围', t.isHdr ? t.hdrLabel :
                  _field(t.videoRangeType ?? t.videoRange, uppercase: true)),
              ('色彩原色', _field(t.colorPrimaries, uppercase: true)),
              ('传递函数', _field(t.colorTransfer)),
              ('码率', _rate(t.bitRate)),
            ]),
          _heading(context, '音轨（${audio.length}）'),
          if (audio.isEmpty) const Text('服务器未报告音轨'),
          for (final (i, t) in audio.indexed)
            _section(context,
                '音轨 ${i + 1}${t.isDefault == true ? ' · 默认' : ''}', [
              ('编码', _field(t.codec, uppercase: true)),
              ('语言', _field(t.language)),
              ('声道数', _number(t.channelCount, '')),
              ('声道布局', _field(t.channelLayout ?? t.channels)),
              ('采样率', _number(t.sampleRate, ' Hz')),
              ('位深', _number(t.bitDepth, ' bit')),
              ('码率', _rate(t.bitRate)),
            ]),
          _heading(context, '字幕（${subtitles.length + extraSubtitles.length}）'),
          if (subtitles.isEmpty && extraSubtitles.isEmpty)
            const Text('服务器未报告字幕轨'),
          for (final (i, t) in subtitles.indexed)
            _section(context,
                '字幕 ${i + 1}${t.isDefault == true ? ' · 默认' : ''}${t.isForced == true ? ' · 强制' : ''}', [
              ('格式', _field(t.codec, uppercase: true)),
              ('语言', _field(t.language)),
              ('类型', t.isExternal == true ? '外挂' :
                  t.isExternal == false ? '内嵌' : _unknown),
            ]),
          for (var i = 0; i < extraSubtitles.length; i++)
            _section(context, '字幕 ${subtitles.length + i + 1}', [
              ('类型', '外挂'),
              ('格式', _externalFormat(extraSubtitles[i].uri)),
              ('语言', _unknown),
            ]),
        ],
      ],
    );
  }

  static String _externalFormat(Uri uri) {
    final match = RegExp(r'\.(srt|ass|ssa|vtt|ttml|sub|idx)$',
        caseSensitive: false).firstMatch(uri.path);
    return match?.group(1)?.toUpperCase() ?? _unknown;
  }

  static Widget _heading(BuildContext context, String title) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      );

  static Widget _section(BuildContext context, String title,
      List<(String, String)> fields) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            for (final (label, value) in fields)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: Text(label)),
                    const SizedBox(width: 8),
                    Expanded(flex: 3, child: Text(value, textAlign: TextAlign.end)),
                  ],
                ),
              ),
          ],
        ),
      );
}

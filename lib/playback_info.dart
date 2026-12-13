import 'dart:async';
// Keep Material API consistent with the rest of the current Flutter app.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'jellyfin_api.dart';
import 'track_labels.dart';
import 'video_delivery.dart';

/// Runtime readings come from the active mpv instance, never inferred from
/// configured preferences or original-file metadata.
class PlaybackInfoPanel extends StatefulWidget {
  final Player player;
  final JellyfinApi api;
  final PlaybackPlan? plan;
  final bool transcoding;
  const PlaybackInfoPanel({super.key, required this.player, required this.api, required this.plan,
    required this.transcoding});

  @override
  State<PlaybackInfoPanel> createState() => _PlaybackInfoPanelState();
}

class _PlaybackInfoPanelState extends State<PlaybackInfoPanel> {
  static const properties = [
    'video-codec', 'video-format', 'hwdec-current', 'video-params/w',
    'video-params/h', 'video-params/pixelformat', 'video-params/primaries',
    'video-params/gamma', 'container-fps', 'estimated-vf-fps', 'video-bitrate',
    'audio-codec', 'audio-params/channel-count', 'audio-params/hr-channels',
    'audio-params/samplerate', 'audio-out-params/hr-channels', 'audio-bitrate',
    'current-vo', 'current-ao', 'frame-drop-count', 'decoder-frame-drop-count',
    'demuxer-cache-duration', 'cache-speed', 'file-format', 'mpv-version',
  ];
  Map<String, String> readings = {};
  Timer? timer;
  Timer? serverTimer;
  LiveVideoDelivery? liveDelivery;
  bool readingDelivery = false;
  bool reading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    timer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_refresh()));
    if (widget.transcoding) {
      unawaited(_refreshDelivery());
      serverTimer = Timer.periodic(const Duration(seconds: 5),
        (_) => unawaited(_refreshDelivery()));
    }
  }

  Future<void> _refresh() async {
    if (reading) return;
    reading = true;
    try {
      final native = widget.player.platform;
      if (native is! NativePlayer) return;
      final entries = await Future.wait(properties.map((key) async {
        String value;
        try { value = (await native.getProperty(key).timeout(const Duration(seconds: 1))).trim(); }
        catch (_) { value = ''; }
        return MapEntry(key, value);
      }));
      if (mounted) setState(() => readings = Map.fromEntries(entries));
    } finally {
      reading = false;
    }
  }

  Future<void> _refreshDelivery() async {
    final plan = widget.plan;
    if (plan == null || readingDelivery) return;
    readingDelivery = true;
    try {
      final result = await widget.api.activeVideoDelivery(plan);
      if (mounted && identical(plan, widget.plan)) {
        setState(() => liveDelivery = result);
      }
    } finally {
      readingDelivery = false;
    }
  }

  @override
  void dispose() {
    serverTimer?.cancel();
    timer?.cancel();
    super.dispose();
  }

  String? _read(String key) {
    final value = readings[key];
    return value == null || value.isEmpty || ['unknown','unavailable','(null)','N/A'].contains(value)
      ? null : value;
  }

  String? _number(String key, String unit, {double scale = 1, int decimals = 1}) {
    final value = double.tryParse(_read(key) ?? '');
    if (value == null || !value.isFinite || value < 0) return null;
    return '${(value / scale).toStringAsFixed(decimals)} $unit';
  }

  Widget _line(String label, Object? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 116, child: Text(label, style: const TextStyle(color: Color(0xFFA0A3AD), fontSize: 12))),
      Expanded(child: SelectableText(value?.toString() ?? '未获取', style: const TextStyle(fontSize: 13))),
    ]),
  );

  Widget _section(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFFA9A0FF))),
      const SizedBox(height: 7), ...rows,
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final video = plan?.videoTrack;
    final delivery = liveDelivery;
    final reasons = delivery != null && delivery.reasons.isNotEmpty
        ? delivery.reasons : plan?.serverDeliveryReasons ?? const <String>[];
    final audio = widget.player.state.track.audio;
    final subtitle = widget.player.state.track.subtitle;
    final hw = _read('hwdec-current');
    final width = _read('video-params/w');
    final height = _read('video-params/h');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(22, 18, 10, 14), child: Row(children: [
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('播放信息', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          SizedBox(height: 4),
          Text('实时数据 · 每秒刷新', style: TextStyle(fontSize: 12, color: Color(0xFFA0A3AD))),
        ])),
        IconButton(tooltip: '关闭', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
      ])),
      const Divider(height: 1),
      Expanded(child: ListView(padding: const EdgeInsets.all(22), children: [
        _section('播放方式', [
          _line('播放方式', delivery?.mode.label ??
              plan?.videoDelivery(serverPath: widget.transcoding).label),
          if (widget.transcoding) ...[
            _line('判断依据', delivery == null ? '播放协商' : 'Jellyfin 实时会话'),
            _line('Jellyfin 返回的原因', reasons.isEmpty
                ? '服务器未返回' : reasons.join('、')),
            if (plan?.videoTranscodeRequested == true)
              _line('客户端请求', '杜比视界兼容回退：请求服务器重编码视频'),
          ],
          _line('实际封装', _read('file-format')),
          _line('缓存时长', _number('demuxer-cache-duration', '秒')),
          _line('读取速率', _number('cache-speed', 'MB/s', scale: 1000000)),
        ]),
        _section('视频解码 · 实时', [
          _line('解码器', _read('video-codec')),
          _line('编码格式', _read('video-format')),
          _line('硬件解码', hw == 'no' || hw == 'none' ? '软件解码' : hw),
          _line('分辨率', width != null && height != null ? '$width × $height' : null),
          _line('像素格式', _read('video-params/pixelformat')),
          _line('色域', _read('video-params/primaries')),
          _line('传递函数', _read('video-params/gamma')),
          _line('源帧率', _number('container-fps', 'fps', decimals: 3)),
          _line('估算输出帧率', _number('estimated-vf-fps', 'fps')),
          _line('视频码率', _number('video-bitrate', 'Mbps', scale: 1000000)),
          _line('渲染丢帧', _read('frame-drop-count')),
          _line('解码丢帧', _read('decoder-frame-drop-count')),
          _line('视频输出', _read('current-vo')),
        ]),
        _section('音频与字幕 · 实时', [
          _line('音频解码器', _read('audio-codec')),
          _line('音轨', trackName(title: audio.title, language: audio.language, fallback: '未标注')),
          _line('输入声道', _read('audio-params/hr-channels') ?? _read('audio-params/channel-count')),
          _line('输出声道', _read('audio-out-params/hr-channels')),
          _line('采样率', _number('audio-params/samplerate', 'kHz', scale: 1000)),
          _line('音频码率', _number('audio-bitrate', 'kbps', scale: 1000, decimals: 0)),
          _line('音频输出', _read('current-ao')),
          _line('字幕', subtitle.id == 'no' ? '关闭' :
            trackName(title: subtitle.title, language: subtitle.language, fallback: '自动 / 未标注')),
          _line('字幕格式', subtitle.codec),
        ]),
        _section('原始媒体 · Jellyfin', [
          _line('媒体源', plan?.displayName),
          _line('视频编码', video?.codec),
          _line('编码配置', video?.profile),
          _line('动态范围', video == null ? null : video.isHdr ? video.hdrLabel : video.videoRange),
          _line('Jellyfin 动态范围类型', video?.videoRangeType),
          _line('DV 版本', video?.dvVersionMajor == null ? null : '${video!.dvVersionMajor}.${video.dvVersionMinor ?? 0}'),
          _line('DV Profile', video?.dolbyVisionProfile),
          _line('DV BL 兼容 ID', video?.dvBlSignalCompatibilityId),
          _line('DV 基础层', video?.blPresentFlag == null ? null : video!.blPresentFlag == 1 ? '存在' : '无'),
          _line('DV RPU', video?.rpuPresentFlag == null ? null : video!.rpuPresentFlag == 1 ? '存在' : '无'),
          _line('DV 增强层', video?.elPresentFlag == null ? null : video!.elPresentFlag == 1 ? '存在' : '无'),
          _line('HDR10+ SEI', video?.hdr10PlusPresentFlag == null ? null : video!.hdr10PlusPresentFlag! ? '存在' : '无'),
          _line('位深', video?.bitDepth == null ? null : '${video!.bitDepth} bit'),
          _line('原始分辨率', video?.width != null && video?.height != null ? '${video!.width} × ${video.height}' : null),
          _line('原始帧率', video?.frameRate),
          _line('播放内核', _read('mpv-version')),
        ]),
        const Text('原始媒体格式不代表实际输出格式。未获取的属性不会用设置值冒充实时数据。',
          style: TextStyle(color: Color(0xFFA0A3AD), fontSize: 12)),
      ])),
    ]);
  }
}

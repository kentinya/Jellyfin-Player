import 'dart:async';
import 'dart:io';
// Keep Material API consistent with the rest of the current Flutter app.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_hdr/media_kit_hdr.dart';
import 'cinema_glass.dart';
import 'desktop_media_info.dart';
import 'jellyfin_api.dart';
import 'playback_probe.dart';
import 'video_audio_device.dart';
import 'video_audio_timing.dart';
import 'video_buffer_profile.dart';
import 'video_chroma_scaling.dart';
import 'video_dithering.dart';
import 'video_downscaling.dart';
import 'video_gamut_mapping.dart';
import 'video_picture_option.dart';
import 'track_labels.dart';
import 'video_delivery.dart';
import 'video_picture_geometry.dart';
import 'video_refresh_match.dart';
import 'video_stutter_sample.dart';
import 'windows_display_modes.dart';

/// Runtime readings come from the active mpv instance, never inferred from
/// configured preferences or original-file metadata.
class PlaybackInfoPanel extends StatefulWidget {
  final Player player;
  final JellyfinApi api;
  final PlaybackPlan? plan;
  final bool transcoding;
  final HdrVideoController? hdrController;
  final bool nativeSurface;
  final String? windowsAudioRequest;
  final String? hdmiAudioRequest;
  final Future<String> Function(String)? readProperty;
  final int Function()? playbackGeneration;
  final Future<Map<String, Object?>?> Function()? readPerformance;
  const PlaybackInfoPanel(
      {super.key,
      required this.player,
      required this.api,
      required this.plan,
      required this.transcoding,
      this.hdrController,
      this.nativeSurface = false,
      this.windowsAudioRequest,
      this.hdmiAudioRequest,
      this.readProperty,
      this.playbackGeneration,
      this.readPerformance});

  @override
  State<PlaybackInfoPanel> createState() => _PlaybackInfoPanelState();
}

class _PlaybackInfoPanelState extends State<PlaybackInfoPanel> {
  static const properties = [
    'video-codec',
    'video-format',
    'hwdec-current',
    'video-params/w',
    'video-params/h',
    'video-params/pixelformat',
    'video-params/primaries',
    'video-params/gamma',
    'container-fps',
    'estimated-vf-fps',
    'video-bitrate',
    'audio-codec',
    'audio-params/channel-count',
    'audio-params/hr-channels',
    'audio-params/samplerate',
    'audio-out-params/hr-channels',
    'audio-bitrate',
    'current-vo',
    'current-ao',
    'avsync',
    'audio-delay',
    'audio-device',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'seeking',
    'paused-for-cache',
    'cache-buffering-state',
    'tone-mapping',
    'scale',
    'options/dscale',
    'options/cscale',
    'deband',
    'dither-depth',
    'video-target-params/primaries',
    'video-target-params/gamma',
    'audio-out-params/format',
    'audio-out-params/samplerate',
    'display-fps',
    'speed',
    'demuxer-cache-duration',
    VideoBufferProfile.property,
    'cache-speed',
    'demuxer-via-network',
    'file-format',
    'mpv-version',
  ];
  PlaybackProbe probe = const PlaybackProbe({});
  PlaybackProbe? previousProbe;
  int? lastGeneration;
  HdrDisplayInfo? display;
  StreamSubscription<HdrDisplayInfo>? displaySubscription;
  Timer? timer;
  Timer? serverTimer;
  LiveVideoDelivery? liveDelivery;
  bool readingDelivery = false;
  bool reading = false;
  Map<String, Object?>? performance;

  @override
  void initState() {
    super.initState();
    displaySubscription = widget.hdrController?.display.listen((value) {
      if (mounted) setState(() => display = value);
    }, onError: (Object _) {});
    unawaited(_refresh());
    timer = Timer.periodic(
        const Duration(seconds: 1), (_) => unawaited(_refresh()));
    if (widget.transcoding) {
      unawaited(_refreshDelivery());
      serverTimer = Timer.periodic(
          const Duration(seconds: 5), (_) => unawaited(_refreshDelivery()));
    }
  }

  Future<void> _refresh() async {
    if (reading) return;
    reading = true;
    try {
      final generation = widget.playbackGeneration?.call();
      final native = widget.player.platform;
      final read = widget.readProperty ??
          (native is NativePlayer ? native.getProperty : null);
      final systemReadings = _readPlatformPerformance();
      final keys = [
        ...properties,
        if (Platform.isWindows && widget.nativeSurface)
          'options/gamut-mapping-mode',
        if (widget.nativeSurface) ...[
          ...VideoPictureGeometry.properties,
          'option-info/cscale/type',
          'option-info/dscale/type',
        ],
      ];
      final entries = await Future.wait(keys.map((key) async {
        String value;
        try {
          value = read == null
              ? ''
              : (await read(key).timeout(const Duration(seconds: 1))).trim();
        } catch (_) {
          value = '';
        }
        return MapEntry(key, value);
      }));
      final system = await systemReadings;
      if (mounted && generation == widget.playbackGeneration?.call()) {
        setState(() {
          previousProbe = lastGeneration == generation ? probe : null;
          lastGeneration = generation;
          probe = PlaybackProbe(Map.fromEntries(entries));
          performance = system;
        });
      }
    } finally {
      reading = false;
    }
  }

  Future<Map<String, Object?>?> _readPlatformPerformance() async {
    final read = widget.readPerformance;
    if (read == null) return null;
    try {
      return await read().timeout(const Duration(milliseconds: 750));
    } catch (_) {
      return null;
    }
  }

  String? _utilization(String key) {
    final value = performance?[key];
    return value is num && value.isFinite && value >= 0 && value <= 100
        ? '${value.toStringAsFixed(1)}%'
        : null;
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
    unawaited(displaySubscription?.cancel());
    serverTimer?.cancel();
    timer?.cancel();
    super.dispose();
  }

  String _frames(int? count) => count == null ? '未确认' : '$count 帧';

  String? _read(String key) => probe.read(key);

  String? _readScaler(VideoPictureOption option) {
    final raw = probe.values[option.property];
    if (raw == null) return null;
    return option.normalize(raw,
        optionType: _read('option-info/${option.mpvName}/type'));
  }

  String? _number(String key, String unit,
          {double scale = 1, int decimals = 1}) =>
      probe.number(key, unit, scale: scale, decimals: decimals);

  String? get _requestedAudioDevice {
    final id = _read('audio-device');
    if (id == null) return null;
    for (final device in videoAudioDeviceOptions(widget.player.state.audioDevices)) {
      if (device.name == id) return videoAudioDeviceLabel(device);
    }
    return '已指定设备（不在当前列表）';
  }

  CinemaGlassPalette get _palette => CinemaGlassPalette.of(context);

  Widget _line(String label, Object? value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 116,
              child: Text(label,
                  style: TextStyle(color: _palette.muted, fontSize: 12))),
          Expanded(
              child: SelectableText(
                  value == null || value.toString().trim().isEmpty
                      ? '未获取'
                      : value.toString(),
                  style: const TextStyle(fontSize: 13))),
        ]),
      );

  Widget _section(String title, List<Widget> rows) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _palette.accent)),
          const SizedBox(height: 7),
          ...rows,
        ]),
      );

  Widget _metric(String label, String? value) => Container(
        constraints: const BoxConstraints(minWidth: 108),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: _palette.selection,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value ?? '未获取',
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(fontSize: 11, color: _palette.muted)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final stutter = VideoStutterSample(probe, previous: previousProbe);
    final avsync = VideoAudioTiming.milliseconds(_read('avsync'));
    final delay = VideoAudioTiming.milliseconds(_read('audio-delay'));
    final plan = widget.plan;
    final video = plan?.videoTrack;
    final delivery = liveDelivery;
    final reasons = delivery != null && delivery.reasons.isNotEmpty
        ? delivery.reasons
        : plan?.serverDeliveryReasons ?? const <String>[];
    final audio = widget.player.state.track.audio;
    final subtitle = widget.player.state.track.subtitle;
    final hw = _read('hwdec-current');
    final width = _read('video-params/w');
    final height = _read('video-params/h');
    final geometry = VideoPictureGeometry(probe, nativeSurface: widget.nativeSurface);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 10, 14),
          child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Text('实时播放诊断',
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('片源、解码、输出与性能',
                      style: TextStyle(fontSize: 12, color: _palette.muted)),
                ])),
            IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close)),
          ])),
      const Divider(height: 1),
      Expanded(
          child: ListView(padding: const EdgeInsets.all(22), children: [
        _section('播放方式', [
          _line(
              '播放方式',
              delivery?.mode.label ??
                  plan?.videoDelivery(serverPath: widget.transcoding).label),
          if (widget.transcoding) ...[
            _line('判断依据', delivery == null ? '播放协商' : 'Jellyfin 实时会话'),
            _line('Jellyfin 返回的原因',
                reasons.isEmpty ? '服务器未返回' : reasons.join('、')),
            if (plan?.videoTranscodeRequested == true)
              _line('客户端请求', '杜比视界兼容回退：请求服务器重编码视频'),
          ],
          _line('实际封装', _read('file-format')),
        ]),
        _section('SOURCE · 原始媒体', [
          _line('媒体源', plan?.displayName),
          _line('视频编码', video?.codec),
          _line('编码配置', video?.profile),
          _line(
              '动态范围',
              video == null
                  ? null
                  : video.isHdr
                      ? video.hdrLabel
                      : video.videoRange),
          _line(
              '位深', video?.bitDepth == null ? null : '${video!.bitDepth} bit'),
          _line(
              '原始分辨率',
              video?.width != null && video?.height != null
                  ? '${video!.width} × ${video.height}'
                  : null),
          _line('原始帧率', video?.frameRate),
          _line(
              '片源码率',
              plan?.bitrate == null
                  ? null
                  : '${(plan!.bitrate! / 1000000).toStringAsFixed(1)} Mbps'),
          _line(
              '原始音轨',
              plan?.tracks
                  .where((t) => t.type == 'Audio')
                  .map((t) => [
                        t.codec,
                        if (t.channels != null) '${t.channels} 声道'
                      ].whereType<String>().join(' · '))
                  .where((label) => label.isNotEmpty)
                  .toSet()
                  .join('、')),
          if (video != null &&
              (video.isDolbyVision || video.hdr10PlusPresentFlag == true))
            ExpansionTile(
              title:
                  const Text('杜比视界／HDR10+ 详情', style: TextStyle(fontSize: 13)),
              tilePadding: EdgeInsets.zero,
              children: [
                _line('Jellyfin 动态范围类型', video.videoRangeType),
                _line(
                    'DV 版本',
                    video.dvVersionMajor == null
                        ? null
                        : '${video.dvVersionMajor}.${video.dvVersionMinor ?? 0}'),
                _line('DV Profile', video.dolbyVisionProfile),
                _line('DV Level', (video.dvLevel ?? 0) > 0 ? video.dvLevel : null),
                _line('DV BL 兼容 ID', video.dvBlSignalCompatibilityId),
                _line(
                    'DV 基础层',
                    video.blPresentFlag == null
                        ? null
                        : video.blPresentFlag == 1
                            ? '存在'
                            : '无'),
                _line(
                    'DV RPU',
                    video.rpuPresentFlag == null
                        ? null
                        : video.rpuPresentFlag == 1
                            ? '存在'
                            : '无'),
                _line(
                    'DV 增强层',
                    video.elPresentFlag == null
                        ? null
                        : video.elPresentFlag == 1
                            ? '存在'
                            : '无'),
                _line(
                    'HDR10+ SEI',
                    video.hdr10PlusPresentFlag == null
                        ? null
                        : video.hdr10PlusPresentFlag!
                            ? '存在'
                            : '无'),
              ],
            ),
        ]),
        if (plan != null)
          ExpansionTile(
            title: const Text('媒体详情'),
            tilePadding: EdgeInsets.zero,
            children: [DesktopMediaDetails(source: plan)],
          ),
        _section('画面缩放', [
          _line('解码尺寸', geometry.decoded ??
              (width != null && height != null ? '$width × $height' : null)),
          _line('缩放前尺寸', geometry.rendererInput),
          _line('视频画面区域', geometry.rendered),
          _line('播放器缩放', geometry.scaling ?? '未确认'),
        ]),
        _section('ENGINE · 播放内核', [
          _line('内核版本', _read('mpv-version')),
          _line('解码器', _read('video-codec')),
          _line('编码格式', _read('video-format')),
          _line('硬件解码', hw == 'no' || hw == 'none' ? '软件解码' : hw),
          _line('分辨率',
              width != null && height != null ? '$width × $height' : null),
          _line('像素格式', _read('video-params/pixelformat')),
          _line('色域', _read('video-params/primaries')),
          _line('传递函数', _read('video-params/gamma')),
          _line('封装标称帧率', _number('container-fps', 'fps', decimals: 3)),
          _line('滤镜链估算帧率', _number('estimated-vf-fps', 'fps', decimals: 3)),
          _line('视频码率', _number('video-bitrate', 'Mbps', scale: 1000000)),
          _line('渲染器', _read('current-vo')),
          _line('色调映射设置', _read('tone-mapping')),
          if (Platform.isWindows && widget.nativeSurface)
            _line('色域映射设置', VideoGamutMapping.settingLabel(
                _read(VideoPictureOption.gamut.property))),
          _line('放大算法设置', _read('scale')),
          _line('缩小算法设置',
              VideoDownscaling.settingLabel(_readScaler(VideoPictureOption.downscale))),
          _line('色度重建设置',
              VideoChromaScaling.settingLabel(_readScaler(VideoPictureOption.chroma))),
          _line('输出抖动设置', VideoDithering.settingLabel(_read('dither-depth'))),
          _line('去色带设置', switch (_read('deband')) {
            'yes' => '开启',
            'no' => '关闭',
            _ => null,
          }),
        ]),
        _section('音频与字幕 · 实时', [
          _line('音频解码器', _read('audio-codec')),
          _line(
              '音轨',
              trackName(
                  title: audio.title,
                  language: audio.language,
                  fallback: '未标注')),
          _line(
              '输入声道',
              _read('audio-params/hr-channels') ??
                  _read('audio-params/channel-count')),
          _line('采样率', _number('audio-params/samplerate', 'kHz', scale: 1000)),
          _line('音频码率',
              _number('audio-bitrate', 'kbps', scale: 1000, decimals: 0)),
          _line(
              '字幕',
              subtitle.id == 'no'
                  ? '关闭'
                  : trackName(
                      title: subtitle.title,
                      language: subtitle.language,
                      fallback: '自动 / 未标注')),
          _line('字幕格式', subtitle.codec),
        ]),
        _section('OUTPUT · 渲染与显示', [
          _line('渲染目标色域', _read('video-target-params/primaries')),
          _line('渲染目标传递函数', probe.renderTransfer),
          _line('系统报告的显示器', display?.screenName),
          _line(
              '系统当前亮度余量', PlaybackProbe.displayHeadroom(display?.edrHeadroom)),
          _line('系统报告的刷新率', _number('display-fps', 'Hz', decimals: 3)),
          _line('刷新率匹配（按标称帧率与倍速）',
              VideoRefreshMatch.describe(probe)),
          if (Platform.isWindows) WindowsDisplayModesReadout(probe: probe),
          _line('屏幕实际信号', '未验证（渲染目标不等于显示链路信号）'),
          _line('音频输出后端', _read('current-ao')),
          _line('指定音频设备', _requestedAudioDevice),
          if (widget.windowsAudioRequest != null)
            _line('Windows 输出请求', widget.windowsAudioRequest),
          if (widget.hdmiAudioRequest != null)
            _line('HDMI 直通设置', widget.hdmiAudioRequest),
          _line('播放器音频输出', probe.audioOutputMode ?? '未确认'),
          _line('内核音频输出格式', probe.audioOutputFormat),
          _line(probe.audioPassthroughCodec == null ? '输出采样率' : '直通载波采样率',
              _number('audio-out-params/samplerate', 'kHz', scale: 1000)),
          if (probe.audioPassthroughCodec != null)
            _line('接收端解码', '未验证；以功放或回音壁显示为准'),
        ]),
        _section('PERFORMANCE · 播放性能', [
          if (widget.readPerformance != null) ...[
            _line('CPU 占用（系统）', _utilization('cpuPercent')),
            _line('GPU 占用（最忙引擎）', _utilization('gpuPercent')),
          ],
          _line('媒体下载速度', probe.networkCacheThroughput ??
              (probe.isNetworkDemuxer == false ? '不适用（非网络片源）' : null)),
          _line('内核音画偏差（非设备测量）',
              avsync == null ? '未确认' : VideoAudioTiming.signed(avsync)),
          _line('手动音画校准',
              delay == null ? '未确认' : VideoAudioTiming.adjustment(delay)),
          _line('缓冲等待', stutter.cacheStatus),
          _line('新增渲染丢帧', _frames(stutter.renderDrops)),
          _line('新增解码丢帧', _frames(stutter.decoderDrops)),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _metric('累计渲染丢帧', _read('frame-drop-count')),
            _metric('缓存时长', _number('demuxer-cache-duration', '秒')),
            if (probe.isNetworkDemuxer != true)
              _metric('缓存读取速率', probe.cacheThroughput),
          ]),
          _line('累计解码丢帧', _read('decoder-frame-drop-count')),
          _line('内核预读缓存上限',
              _number(VideoBufferProfile.property, 'MiB',
                  scale: 1048576, decimals: 0) ?? '未确认'),
        ]),
        Text('原始媒体格式不代表实际输出格式。未获取的属性不会用设置值冒充实时数据。',
            style: TextStyle(color: _palette.muted, fontSize: 12)),
      ])),
    ]);
  }
}

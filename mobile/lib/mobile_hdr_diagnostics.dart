import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_hdr_luminance.dart';

/// Android declares capabilities, not the active output or measured brightness.
class AndroidHdrDisplayCapabilities {
  AndroidHdrDisplayCapabilities._(
    this.types,
    this.modeSpecific,
    this.desiredMaxLuminance,
    this.desiredMaxAverageLuminance,
    this.desiredMinLuminance,
  );
  final Set<int> types;
  final bool modeSpecific;
  // Display-wide desired content luminance in cd/m², including on API 34+.
  final double? desiredMaxLuminance;
  final double? desiredMaxAverageLuminance;
  final double? desiredMinLuminance;

  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );

  static AndroidHdrDisplayCapabilities? parse(Object? snap) {
    if (snap is! Map ||
        snap['types'] is! List ||
        snap['modeSpecific'] is! bool) {
      return null;
    }
    final raw = snap['types'] as List;
    if (raw.any((n) => n is! int || n < 1)) return null;
    final peak = raw.isEmpty ? null : _luminance(snap['desiredMaxLuminance']);
    final average =
        raw.isEmpty ? null : _luminance(snap['desiredMaxAverageLuminance']);
    final minimum = raw.isEmpty
        ? null
        : _luminance(snap['desiredMinLuminance'], allowZero: true);
    return AndroidHdrDisplayCapabilities._(
      Set.unmodifiable(raw.cast<int>()),
      snap['modeSpecific'] as bool,
      peak != null &&
              MobileHdrTargetPeak.isValid(peak) &&
              (average == null || average <= peak) &&
              (minimum == null || minimum < peak)
          ? peak
          : null,
      average,
      minimum,
    );
  }

  static double? _luminance(Object? value, {bool allowZero = false}) {
    if (value is! num ||
        !value.isFinite ||
        value > MobileHdrTargetPeak.maxNits ||
        !(value > 0 || allowZero && value == 0)) {
      return null;
    }
    return value.toDouble();
  }

  /// Read on demand: the active display can change when casting or docking.
  static Future<AndroidHdrDisplayCapabilities?> read() async {
    try {
      return parse(await _channel
          .invokeMethod<Object?>('displayHdrSnapshot')
          .timeout(const Duration(milliseconds: 500)));
    } catch (_) {
      return null;
    }
  }

  bool get supportsHdr10 => types.contains(2);

  static const luminanceField = '屏幕声明的 HDR 亮度能力';

  String? get luminanceLabel {
    final values = [
      if (desiredMaxLuminance case final nits?) '峰值 $nits nit',
      if (desiredMaxAverageLuminance case final nits?) '最大帧均值 $nits nit',
      if (desiredMinLuminance case final nits?) '最小值 $nits nit',
    ];
    return values.isEmpty ? null : '${values.join(' · ')}（非实时亮度）';
  }

  String get label {
    final scope = modeSpecific ? '当前显示模式' : '当前屏幕';
    if (types.isEmpty) return '$scope未报告 HDR 格式';
    return [
      for (final (id, name) in const [
        (2, 'HDR10'),
        (4, 'HDR10+'),
        (3, 'HLG'),
        (1, 'Dolby Vision')
      ])
        if (types.contains(id)) name,
      if (types.any((id) => id > 4)) '其他 HDR 类型',
    ].join(' / ');
  }
}

enum MobileHdrSurfacePath {
  flutterTexture('MediaKit → Flutter 纹理（非屏幕回读）'),
  nativeDirect('MediaCodec → Android SurfaceView（非屏幕回读）'),
  vidzerGpu('Vidzer libmpv gpu-next → Android EGL 窗口（非屏幕回读）'),
  media3Dolby('Media3 → Dolby Vision 解码器 → Android SurfaceView（非屏幕回读）'),
  media3Hdr10Base('Media3 → HEVC Main 10 → Android SurfaceView（非屏幕回读）');

  const MobileHdrSurfacePath(this.label);
  final String label;
}

class MobileHdrDiagnostics {
  const MobileHdrDiagnostics(
      {this.source,
      this.decoderGamma,
      this.decoderPrimaries,
      this.filterGamma,
      this.filterPrimaries,
      this.targetGamma,
      this.targetPrimaries,
      this.display,
      this.surface = MobileHdrSurfacePath.flutterTexture});

  final MediaTrackInfo? source;
  final String? decoderGamma, decoderPrimaries, filterGamma, filterPrimaries;
  final String? targetGamma, targetPrimaries;
  final AndroidHdrDisplayCapabilities? display;
  final MobileHdrSurfacePath surface;

  static const unknown = '未报告';

  static MediaTrackInfo? selectSourceTrack(PlaybackPlan? plan) {
    final videos = plan?.tracks.where((t) => t.type == 'Video').toList() ?? [];
    if (videos.length == 1) return videos.single;
    final preferred = videos.where((t) => t.isDefault == true).toList();
    return preferred.length == 1 ? preferred.single : null;
  }

  static Future<MobileHdrDiagnostics> read({
    required PlaybackPlan? plan,
    required Future<String?> Function(String) property,
    MobileHdrSurfacePath surface = MobileHdrSurfacePath.flutterTexture,
    Future<AndroidHdrDisplayCapabilities?> Function() displayRead =
        AndroidHdrDisplayCapabilities.read,
  }) async {
    // video-out-params is downstream of filters, not the render target.
    final values = await (
      property('video-dec-params/gamma'),
      property('video-dec-params/primaries'),
      property('video-out-params/gamma'),
      property('video-out-params/primaries'),
      property('video-target-params/gamma'),
      property('video-target-params/primaries'),
      displayRead(),
    ).wait;
    final (gamma, prim, filtered, filteredPrim, target, targetPrim, caps) =
        values;
    return MobileHdrDiagnostics(
      source: selectSourceTrack(plan),
      decoderGamma: gamma,
      decoderPrimaries: prim,
      filterGamma: filtered,
      filterPrimaries: filteredPrim,
      targetGamma: target,
      targetPrimaries: targetPrim,
      display: caps,
      surface: surface,
    );
  }

  static const chainFields = [
    '协商的送流方式',
    'HDR10 原片试播',
    '原片动态范围（Jellyfin）',
    '解码后色彩（mpv）',
    '解码后色彩（MediaCodec）',
    '滤镜后色彩（mpv）',
    '渲染目标色彩（mpv）',
    '链路观察',
    '安卓视频表面',
    '窗口输出',
    '当前屏幕支持的 HDR 格式',
    AndroidHdrDisplayCapabilities.luminanceField,
    'HDR 渲染目标峰值（mpv）',
    '屏幕实际输出',
  ];

  static String copyText(Map<String, String> rows) => [
        'Jellyfin Cinema · 安卓色彩诊断',
        for (final key in chainFields)
          if (rows.containsKey(key)) '$key：${rows[key]}',
      ].join('\n');

  String get chainObservation {
    final decoded = _kind(decoderGamma);
    final filtered = _kind(filterGamma);
    final target = _kind(targetGamma);
    if (decoded == _Transfer.hdr && filtered == _Transfer.sdr) {
      return '解码读数为 HDR，滤镜出口已报告 SDR。';
    }
    if (filtered == _Transfer.hdr && target == _Transfer.sdr) {
      return '滤镜出口仍为 HDR，渲染目标已报告 SDR。';
    }
    if (decoded == _Transfer.hdr && target == _Transfer.sdr) {
      return '解码读数为 HDR，渲染目标为 SDR；缺少滤镜读数，不能定位转换位置。';
    }
    if (decoded == _Transfer.sdr && _sourceLooksHdr) {
      return '原片标记为 HDR，但本次解码读数为 SDR；需同时检查实际送流方式。';
    }
    if (decoded == _Transfer.hdr && target == _Transfer.hdr) {
      if (filtered == _Transfer.hdr) {
        return '解码、滤镜出口和渲染目标均声明 HDR；屏幕输出仍未确认。';
      }
      return '解码与渲染目标均声明 HDR；缺少滤镜或屏幕输出证据。';
    }
    if (decoded == _Transfer.sdr && target == _Transfer.sdr) {
      return '解码与渲染目标均报告 SDR。';
    }
    return '读数不足，无法判断 HDR 信号是否保留。';
  }

  bool get _sourceLooksHdr => source?.isHdr ?? false;

  static _Transfer? _kind(String? raw) => switch (_readable(raw)) {
        'pq' ||
        'smpte2084' ||
        'st2084' ||
        'hlg' ||
        'arib-std-b67' =>
          _Transfer.hdr,
        'srgb' ||
        'bt.1886' ||
        'bt1886' ||
        'bt.709' ||
        'bt709' ||
        'gamma2.2' ||
        'gamma2.4' ||
        'gamma22' ||
        'gamma24' =>
          _Transfer.sdr,
        _ => null,
      };

  Map<String, String> get rows => {
        '原片动态范围（Jellyfin）': sourceLabel(source),
        '解码后色彩（mpv）': _colour(decoderGamma, decoderPrimaries),
        '滤镜后色彩（mpv）': _colour(filterGamma, filterPrimaries),
        '渲染目标色彩（mpv）': _colour(targetGamma, targetPrimaries),
        '链路观察': chainObservation,
        '安卓视频表面': surface.label,
        '当前屏幕支持的 HDR 格式': display?.label ?? unknown,
        if (display?.luminanceLabel case final label?)
          AndroidHdrDisplayCapabilities.luminanceField: label,
        // These are mpv internal parameters and Android capability declarations,
        // not proof of compositor/display signalling or an HDMI output mode.
        '屏幕实际输出': '未确认（未取得安卓显示链路状态）',
      };

  static String sourceLabel(MediaTrackInfo? source) {
    if (source == null) return unknown;
    if (source.isHdr) return source.hdrLabel;
    final type =
        (source.videoRangeType ?? source.videoRange)?.trim().toLowerCase();
    final transfer = source.colorTransfer?.trim().toLowerCase();
    if (type == 'sdr' ||
        const {'bt709', 'bt.709', 'srgb', 'smpte170m'}.contains(transfer)) {
      return 'SDR';
    }
    return unknown;
  }

  static String? _readable(String? value) {
    final text = value?.trim().toLowerCase();
    if (text == null ||
        !RegExp(r'^[a-z0-9 ._+-]{1,40}$').hasMatch(text) ||
        const {'auto', 'unknown', 'unset', 'none'}.contains(text)) {
      return null;
    }
    return text;
  }

  static String _colour(String? gamma, String? primaries) {
    final transfer = switch (_readable(gamma)) {
      'pq' || 'smpte2084' || 'st2084' => 'PQ',
      'hlg' || 'arib-std-b67' => 'HLG',
      'bt.1886' || 'bt1886' => 'BT.1886',
      'srgb' => 'sRGB',
      final value => value,
    };
    final primary = switch (_readable(primaries)) {
      'bt.2020' || 'bt2020' => 'BT.2020',
      'bt.709' || 'bt709' => 'BT.709',
      final value => value,
    };
    if (transfer == null && primary == null) return unknown;
    return [if (transfer != null) transfer, if (primary != null) primary]
        .join(' · ');
  }
}

enum _Transfer { hdr, sdr }

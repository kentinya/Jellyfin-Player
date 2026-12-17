import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

/// Android only declares which HDR formats the active display/mode accepts.
class AndroidHdrDisplayCapabilities {
  AndroidHdrDisplayCapabilities._(this.types, this.modeSpecific);
  final Set<int> types;
  final bool modeSpecific;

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
    return AndroidHdrDisplayCapabilities._(
      Set.unmodifiable(raw.cast<int>()),
      snap['modeSpecific'] as bool,
    );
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

class MobileHdrDiagnostics {
  const MobileHdrDiagnostics(
      {this.source,
      this.decoderGamma,
      this.decoderPrimaries,
      this.targetGamma,
      this.targetPrimaries,
      this.display});

  final MediaTrackInfo? source;
  final String? decoderGamma, decoderPrimaries, targetGamma, targetPrimaries;
  final AndroidHdrDisplayCapabilities? display;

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
    Future<AndroidHdrDisplayCapabilities?> Function() displayRead =
        AndroidHdrDisplayCapabilities.read,
  }) async {
    // video-out-params is downstream of filters, not the render target.
    final values = await (
      property('video-dec-params/gamma'),
      property('video-dec-params/primaries'),
      property('video-target-params/gamma'),
      property('video-target-params/primaries'),
      displayRead(),
    ).wait;
    final (gamma, prim, target, targetPrim, caps) = values;
    return MobileHdrDiagnostics(
      source: selectSourceTrack(plan),
      decoderGamma: gamma,
      decoderPrimaries: prim,
      targetGamma: target,
      targetPrimaries: targetPrim,
      display: caps,
    );
  }

  Map<String, String> get rows => {
        '原片动态范围（Jellyfin）': _sourceLabel(source),
        '解码后色彩（mpv）': _colour(decoderGamma, decoderPrimaries),
        '渲染目标色彩（mpv）': _colour(targetGamma, targetPrimaries),
        '当前屏幕支持的 HDR 格式': display?.label ?? unknown,
        // These are mpv internal parameters and Android capability declarations,
        // not proof of compositor/display signalling or an HDMI output mode.
        '屏幕实际输出': '未确认（未取得安卓显示链路状态）',
      };

  static String _sourceLabel(MediaTrackInfo? source) {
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

import 'video_tone_mapping.dart';

enum VideoRenderTransfer {
  sdr('SDR'),
  pq('PQ'),
  hlg('HLG');

  const VideoRenderTransfer(this.label);
  final String label;

  static VideoRenderTransfer? parse(String? raw) =>
      switch (raw?.trim().toLowerCase()) {
        'pq' || 'st2084' || 'smpte2084' => pq,
        'hlg' || 'arib-std-b67' => hlg,
        'sdr' ||
        'bt.1886' ||
        'bt.709' ||
        'srgb' ||
        'gamma1.8' ||
        'gamma2.0' ||
        'gamma2.2' ||
        'gamma2.4' ||
        'gamma2.6' ||
        'gamma2.8' ||
        'prophoto' =>
          sdr,
        _ => null,
      };
}

/// What the renderer receives and targets, not a reading from the display.
typedef VideoToneMappingPath = ({
  VideoRenderTransfer? input,
  VideoRenderTransfer? target,
  bool gpuNext,
  bool dolby,
  bool compatibleBase,
  bool hdr10Plus,
  bool hdr10Input,
  bool hdr10Target,
});

const VideoToneMappingPath videoToneMappingUnavailable = (
  input: null,
  target: null,
  gpuNext: false,
  dolby: false,
  compatibleBase: false,
  hdr10Plus: false,
  hdr10Input: false,
  hdr10Target: false,
);

/// Android's gpu-next render-API surface reports VO libmpv, so only its
/// verified owner may pass gpuNextSurface and the acquired window transfer.
Future<VideoToneMappingPath> readVideoToneMappingPath(
  Future<String> Function(String) read, {
  bool gpuNextSurface = false,
  String? windowTarget,
  bool compatibleBase = false,
}) async {
  final vo = await read('current-vo');
  if (vo.trim() != (gpuNextSurface ? 'libmpv' : 'gpu-next')) {
    return videoToneMappingUnavailable;
  }
  final values = await Future.wait([
    read('video-out-params/gamma'),
    read('video-out-params/colormatrix'),
    read('video-out-params/primaries'),
    windowTarget == null
        ? read('video-target-params/gamma')
        : Future.value(windowTarget),
    windowTarget == null
        ? read('video-target-params/primaries')
        : Future.value(windowTarget == 'pq' ? 'bt.2020' : ''),
    read('video-out-params/scene-max-r'),
    read('video-out-params/scene-max-g'),
    read('video-out-params/scene-max-b'),
    read('video-params/colormatrix'),
  ]);
  final input = VideoRenderTransfer.parse(values[0]);
  final target = VideoRenderTransfer.parse(values[3]);
  final dolby = values[1].trim().toLowerCase() == 'dolbyvision';
  final filteredDolby = values[8].trim().toLowerCase() == 'dolbyvision' &&
      values[1].trim().isNotEmpty &&
      input != null &&
      !dolby;
  bool bt2020(String value) =>
      const {'bt.2020', 'bt2020'}.contains(value.trim().toLowerCase());
  // mpv exposes these properties only for HDR10+ metadata. A zero or
  // unavailable readout is not evidence; computed max-pq-y is different.
  final hdr10Plus = input == VideoRenderTransfer.pq &&
      !dolby &&
      values.getRange(5, 8).any((raw) {
        final value = double.tryParse(raw.trim());
        return value != null && value.isFinite && value > 0;
      });
  return (
    input: input,
    target: target,
    gpuNext: true,
    dolby: dolby,
    compatibleBase: (compatibleBase || filteredDolby) && !dolby,
    hdr10Plus: hdr10Plus,
    hdr10Input: input == VideoRenderTransfer.pq && bt2020(values[2]),
    hdr10Target: target == VideoRenderTransfer.pq && bt2020(values[4]),
  );
}

extension VideoToneMappingChoices on VideoToneMappingPath {
  List<VideoToneMapping> get choices {
    if (!gpuNext ||
        target == null ||
        target == VideoRenderTransfer.hlg ||
        (!dolby && (input == null || input == VideoRenderTransfer.sdr))) {
      return const [];
    }
    return [
      VideoToneMapping.original,
      VideoToneMapping.spline,
      if (!dolby && input == VideoRenderTransfer.pq) VideoToneMapping.bt2390,
      if (!dolby &&
          hdr10Input &&
          !hdr10Plus &&
          target == VideoRenderTransfer.sdr)
        VideoToneMapping.bt2446a,
      if (hdr10Plus && hdr10Target) VideoToneMapping.st2094_40,
    ];
  }

  String? get label {
    final from = dolby
        ? '杜比色彩处理'
        : hdr10Plus
            ? 'HDR10+'
            : hdr10Input
                ? 'HDR10'
                : input?.label;
    final to = hdr10Target ? 'HDR10' : target?.label;
    if (from == null || to == null) return null;
    return '$from → $to（${compatibleBase ? '兼容底层 · ' : ''}渲染目标）';
  }

  String get unavailableReason {
    if (!gpuNext) return '当前输出不是可调的本地 gpu-next 路径。';
    if (target == null || (!dolby && input == null)) return '输入或渲染目标未确认。';
    if (target == VideoRenderTransfer.hlg) return '当前为 HLG 输出，不提供转换曲线。';
    return 'SDR 输入不使用 HDR 色调映射；SDR 转 HDR 独立设置。';
  }
}

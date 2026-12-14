import 'playback_probe.dart';

/// Compares configured display refresh with nominal stream timing. This is
/// not a measurement of frame presentation, judder, or the HDMI signal.
abstract final class VideoRefreshMatch {
  static String describe(PlaybackProbe probe, {double? refreshHz}) {
    final source = _positive(probe, 'container-fps');
    final refresh = refreshHz ?? _positive(probe, 'display-fps');
    final speed = _positive(probe, 'speed');
    if (source == null || refresh == null || speed == null) return '未确认';
    final estimate = _positive(probe, 'estimated-vf-fps');
    if (estimate != null && (estimate / source - 1).abs() > 0.02) {
      return '暂不判断（估算帧率与标称帧率差异较大）';
    }
    final ratio = refresh / (source * speed);
    if (!ratio.isFinite || ratio <= 0 || ratio > 1000) return '未确认';
    final nearest = ratio.round();
    final error = nearest == 0 ? double.infinity : (ratio / nearest - 1).abs();
    final comparison = '约 ${ratio.toStringAsFixed(3)}×';
    if (error <= 0.0002) return '$nearest× 整数倍匹配';
    if (error <= 0.002) return '接近 $nearest×（非精确匹配）';
    if (ratio < 1) return '刷新率低于视频帧率（$comparison）';
    if ((ratio / 2.5 - 1).abs() <= 0.002) return '非整数倍（$comparison，接近 3:2 节奏）';
    return '非整数倍（$comparison）';
  }

  static double? _positive(PlaybackProbe probe, String key) {
    final value = double.tryParse(probe.read(key) ?? '');
    return value != null && value.isFinite && value > 0 ? value : null;
  }
}

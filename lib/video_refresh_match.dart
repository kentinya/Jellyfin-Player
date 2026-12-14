import 'playback_probe.dart';

/// Compares configured display refresh with nominal stream timing. This is
/// not a measurement of frame presentation, judder, or the HDMI signal.
abstract final class VideoRefreshMatch {
  static const _exactTolerance = 0.0002;
  static const _nearTolerance = 0.002;

  /// A suggestion from driver labels, never a claim about their actual timing.
  /// If the active output is already an integer multiple, leave it alone.
  static int? suggestNominalTrial(
    PlaybackProbe probe, {
    required double currentHz,
    required Iterable<int> nominalModes,
  }) {
    final fps = _effectiveFps(probe);
    if (fps == null || !currentHz.isFinite || currentHz <= 1) return null;
    final currentError = _integerError(currentHz / fps);
    if (currentError <= _exactTolerance) return null;

    final possible = nominalModes.where((hz) {
      final error = _integerError(hz / fps);
      return hz > 1 &&
          hz != currentHz &&
          error <= _nearTolerance &&
          error < currentError;
    }).toList()
      ..sort((a, b) {
        final aExact = _integerError(a / fps) <= _exactTolerance;
        final bExact = _integerError(b / fps) <= _exactTolerance;
        if (aExact != bExact) return aExact ? -1 : 1;
        final closer = (a - currentHz).abs().compareTo((b - currentHz).abs());
        return closer != 0 ? closer : a.compareTo(b);
      });
    return possible.isEmpty ? null : possible.first;
  }

  static double? _effectiveFps(PlaybackProbe probe) {
    final source = _positive(probe, 'container-fps');
    final speed = _positive(probe, 'speed');
    if (source == null || speed == null) return null;
    final estimate = _positive(probe, 'estimated-vf-fps');
    if (estimate != null && (estimate / source - 1).abs() > 0.02) return null;
    final effective = source * speed;
    return effective.isFinite && effective > 0 ? effective : null;
  }

  static double _integerError(double ratio) {
    if (!ratio.isFinite || ratio <= 0 || ratio > 1000) return double.infinity;
    final nearest = ratio.round();
    return nearest == 0 ? double.infinity : (ratio / nearest - 1).abs();
  }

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
    final error = _integerError(ratio);
    final comparison = '约 ${ratio.toStringAsFixed(3)}×';
    if (error <= _exactTolerance) return '$nearest× 整数倍匹配';
    if (error <= _nearTolerance) return '接近 $nearest×（非精确匹配）';
    if (ratio < 1) return '刷新率低于视频帧率（$comparison）';
    if ((ratio / 2.5 - 1).abs() <= 0.002) return '非整数倍（$comparison，接近 3:2 节奏）';
    return '非整数倍（$comparison）';
  }

  static double? _positive(PlaybackProbe probe, String key) {
    final value = double.tryParse(probe.read(key) ?? '');
    return value != null && value.isFinite && value > 0 ? value : null;
  }
}

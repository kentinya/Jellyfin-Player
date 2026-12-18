import 'package:flutter/services.dart';

/// Local counters, with a CPU denominator of all cores available to the app.
class MobilePlaybackCounters {
  const MobilePlaybackCounters({
    required this.elapsedMs,
    required this.cpuMs,
    required this.cores,
    required this.receivedBytes,
    this.gpuPercent,
  });

  final int elapsedMs, cpuMs, cores, receivedBytes;
  final double? gpuPercent;

  static const _channel = MethodChannel('app.jellyfincinema/playback_metrics');

  static Future<MobilePlaybackCounters?> read() async {
    try {
      final result = await _channel
          .invokeMapMethod<String, num?>('snapshot')
          .timeout(const Duration(milliseconds: 900));
      if (result == null) return null;
      return MobilePlaybackCounters(
        elapsedMs: result['time']?.toInt() ?? -1,
        cpuMs: result['cpu']?.toInt() ?? -1,
        cores: result['cores']?.toInt() ?? 0,
        receivedBytes: result['rx']?.toInt() ?? -1,
        gpuPercent: result['gpu']?.toDouble(),
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, String> rows(MobilePlaybackCounters? previous) {
    final elapsed = previous == null ? 0 : elapsedMs - previous.elapsedMs;
    final cpuDelta = previous == null ? -1 : cpuMs - previous.cpuMs;
    final networkDelta =
        previous == null ? -1 : receivedBytes - previous.receivedBytes;
    final cpu = previous != null &&
            elapsed > 0 &&
            cores > 0 &&
            cores == previous.cores &&
            previous.cpuMs >= 0 &&
            cpuDelta >= 0
        ? (100 * cpuDelta / elapsed / cores).clamp(0, 100)
        : null;
    final gpu = gpuPercent;
    final network = previous != null &&
            elapsed > 0 &&
            previous.receivedBytes >= 0 &&
            networkDelta >= 0
        ? networkDelta * 8 / elapsed / 1000
        : null;
    return {
      'CPU（播放器进程）': cpu == null
          ? (previous == null ? '采样中…' : '未报告')
          : '${cpu.toStringAsFixed(1)}%',
      'GPU（整机）': gpu != null && gpu >= 0 && gpu <= 100
          ? '${gpu.toStringAsFixed(0)}%'
          : '设备未开放',
      '接收网速（本应用）': network == null
          ? (previous == null ? '采样中…' : '未报告')
          : network > 0 && network < .01
              ? '<0.01 Mbps'
              : '${network.toStringAsFixed(2)} Mbps',
    };
  }
}

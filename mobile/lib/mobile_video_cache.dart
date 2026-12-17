import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/video_buffer_profile.dart';

class AndroidVideoMemory {
  const AndroidVideoMemory(this.total, this.available, this.threshold);

  final int total, available, threshold;
  static const mib = 1024 * 1024;
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );

  static AndroidVideoMemory? parse(Object? raw) {
    if (raw is! Map || raw['lowRam'] != false || raw['lowMemory'] != false) {
      return null;
    }
    final total = raw['totalBytes'];
    final available = raw['availableBytes'];
    final threshold = raw['thresholdBytes'];
    if (total is! int ||
        available is! int ||
        threshold is! int ||
        total <= 0 ||
        available <= 0 ||
        available > total ||
        threshold < 0 ||
        threshold >= available) {
      return null;
    }
    return AndroidVideoMemory(total, available, threshold);
  }

  static Future<AndroidVideoMemory?> read() async {
    try {
      return parse(await _channel
          .invokeMethod<Object?>('videoMemorySnapshot')
          .timeout(const Duration(milliseconds: 350)));
    } catch (_) {
      return null;
    }
  }

  int? get forwardLimit {
    // Measured usable RAM can be slightly below the marketed device capacity.
    // Leave headroom above the OS pressure threshold, even with disk caching.
    for (final (minimum, cap) in [(7680, 128), (5632, 96), (3584, 64)]) {
      if (total >= minimum * mib &&
          available - threshold >= (cap * 4 > 256 ? cap * 4 : 256) * mib) {
        return cap * mib;
      }
    }
    return null;
  }
}

class MobileVideoCache {
  const MobileVideoCache._(this.status);

  final String status;
  static const property = VideoBufferProfile.property;
  static const disabled = MobileVideoCache._('默认');
  static const unavailable = MobileVideoCache._('保留默认设置（设备内存不足或未确认）');

  static int? bytes(String? raw) {
    final value = int.tryParse(raw?.trim() ?? '');
    return value != null && value > 0 ? value : null;
  }

  static String describe(String? raw) {
    final value = bytes(raw);
    return value == null
        ? '未报告'
        : '${(value / AndroidVideoMemory.mib).toStringAsFixed(0)} MiB';
  }

  static Future<MobileVideoCache> prepare({
    required bool enabled,
    required bool isNetworkVideo,
    required bool Function() isCurrent,
    Future<AndroidVideoMemory?> Function() readMemory = AndroidVideoMemory.read,
    required Future<String?> Function(String) read,
    required Future<void> Function(String, String) write,
  }) async {
    if (!enabled || !isNetworkVideo || !isCurrent()) return disabled;
    try {
      final proposed = (await readMemory())?.forwardLimit;
      if (proposed == null || !isCurrent()) return unavailable;
      final baseline = bytes(await read(property));
      if (!isCurrent()) return disabled;
      if (baseline == null) return const MobileVideoCache._('未调整（默认上限未能回读）');
      if (baseline >= proposed) return const MobileVideoCache._('保留当前较高上限');
      await write(property, '$proposed');
      final applied = bytes(await read(property));
      return applied == proposed
          ? const MobileVideoCache._('高码率缓存已应用')
          : const MobileVideoCache._('高码率缓存未确认生效');
    } catch (_) {
      return const MobileVideoCache._('高码率缓存未确认生效');
    }
  }
}

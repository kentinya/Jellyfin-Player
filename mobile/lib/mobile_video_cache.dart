import 'dart:math' as math;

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

  int? limitFor(int requestedMiB) {
    if (!VideoBufferProfile.isValid(requestedMiB)) return null;
    // Leave room for the decoder, rendering and the rest of the system.
    final headroom = available - threshold;
    if (total < 3584 * mib || headroom < 256 * mib) return null;
    final safeMiB = math.min(total ~/ (8 * mib), headroom ~/ (4 * mib));
    return math.min(requestedMiB, safeMiB) * mib;
  }
}

class MobileVideoCache {
  const MobileVideoCache._(this.status, this.targetBytes);

  final String status;
  final int? targetBytes;

  static const property = VideoBufferProfile.property;
  static const disabled = MobileVideoCache._('默认', null);
  static const unavailable = MobileVideoCache._('保留默认设置（设备内存不足或未确认）', null);

  static String describe(String? raw) {
    final value = int.tryParse(raw?.trim() ?? '');
    return value == null || value <= 0
        ? '未报告'
        : '${(value / AndroidVideoMemory.mib).toStringAsFixed(0)} MiB';
  }

  static Future<MobileVideoCache> resolve({
    required int? sizeMiB,
    required bool isNetworkVideo,
    Future<AndroidVideoMemory?> Function() readMemory = AndroidVideoMemory.read,
  }) async {
    if (sizeMiB == null ||
        !VideoBufferProfile.isValid(sizeMiB) ||
        !isNetworkVideo) {
      return disabled;
    }
    final target = (await readMemory())?.limitFor(sizeMiB);
    if (target == null) return unavailable;
    final appliedMiB = target ~/ AndroidVideoMemory.mib;
    return MobileVideoCache._(
      appliedMiB == sizeMiB
          ? '自定义 · $sizeMiB MiB'
          : '内存保护 · $appliedMiB MiB（设置为 $sizeMiB MiB）',
      target,
    );
  }

  Future<MobileVideoCache> applyToMpv({
    required bool Function() isCurrent,
    required Future<String?> Function(String) read,
    required Future<void> Function(String, String) write,
  }) async {
    final target = targetBytes;
    if (target == null || !isCurrent()) return this;
    const timeout = Duration(milliseconds: 450);
    try {
      await write(property, '$target').timeout(timeout);
      if (!isCurrent()) return this;
      final applied = await read(property).timeout(timeout);
      if (int.tryParse(applied?.trim() ?? '') == target) return this;
    } catch (_) {
      // A rejected optional cache setting must not prevent playback.
    }
    return const MobileVideoCache._('自定义缓存未确认生效', null);
  }
}

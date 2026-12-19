import 'dart:async';

/// A snapshot of the failing mpv instance, taken before it is stopped.
class MobileP5FailureStatus {
  const MobileP5FailureStatus({
    this.hwdec = '—',
    this.coreIdle = '—',
    this.pausedForCache = '—',
    this.cacheTime = '—',
    this.lastError,
  });

  final String hwdec, coreIdle, pausedForCache, cacheTime;
  final String? lastError;

  static Future<MobileP5FailureStatus> capture({
    required Future<String> Function(String) read,
    required String? Function() lastError,
  }) async {
    Future<String> property(String key, RegExp expected) async {
      try {
        final value =
            (await read(key).timeout(const Duration(milliseconds: 450))).trim();
        return expected.hasMatch(value) ? value : '—';
      } catch (_) {
        return '—';
      }
    }

    final flag = RegExp(r'^(yes|no|true|false)$');
    final (hwdec, idle, buffering, time) = await (
      property('hwdec-current', RegExp(r'^[a-zA-Z0-9_-]{1,40}$')),
      property('core-idle', flag),
      property('paused-for-cache', flag),
      property('demuxer-cache-time', RegExp(r'^-?\d{1,12}(\.\d{1,9})?$')),
    ).wait;
    return MobileP5FailureStatus(
      hwdec: hwdec,
      coreIdle: idle,
      pausedForCache: buffering,
      cacheTime: time == '—' ? time : '$time s',
      lastError: lastError(),
    );
  }

  String appendTo(String message) => '$message\n'
      'hwdec-current: $hwdec · core-idle: $coreIdle\n'
      'paused-for-cache: $pausedForCache · demuxer-cache-time: $cacheTime\n'
      'mpv: ${lastError ?? '无错误日志'}';

  /// Keep only error/fatal from this attempt; never include credential lines.
  static String? errorLine({
    required String level,
    required String prefix,
    required String text,
  }) {
    if (!const {'error', 'fatal'}.contains(level.trim().toLowerCase())) {
      return null;
    }
    var line = text
        .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (line.isEmpty) return null;
    if (RegExp(
      r'authorization|cookie|bearer|basic\s|api[_-]?key|token|password|secret|credential|signature|x-emby|x-mediabrowser',
      caseSensitive: false,
    ).hasMatch(line)) {
      line = '[含凭据的错误已隐藏]';
    } else {
      line = line
          .replaceAll(RegExp(r'\b[\w+.-]+://\S+'), '[地址已隐藏]')
          .replaceAll(RegExp(r'(?<![\w/])(?:[A-Za-z]:[\\/]|/)\S+'), '[路径已隐藏]')
          .replaceAll(RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b'), '[地址已隐藏]');
    }
    if (line.length > 160) line = '${line.substring(0, 160)}…';
    final tag = prefix.trim();
    return RegExp(r'^[A-Za-z0-9_/-]{1,32}$').hasMatch(tag)
        ? '[$tag] $line'
        : line;
  }
}

/// Byte-range recovery belongs to the existing HTTP input, not a new
/// playback session. Keeping the input open preserves demuxer/track state.
abstract final class MobileNetworkRecovery {
  static const option = 'options/stream-lavf-o';
  static const maxLocalWait = Duration(seconds: 28);
  static const _values = {
    'reconnect': '1',
    'reconnect_on_network_error': '1',
    'reconnect_streamed': '0',
    'reconnect_at_eof': '0',
    'reconnect_delay_max': '8',
    'reconnect_delay_total_max': '25',
    'reconnect_max_retries': '5',
  };

  static bool supports(Uri source,
          {required bool original, required bool trial}) =>
      original &&
      !trial &&
      source.host.isNotEmpty &&
      (source.scheme == 'https' || source.scheme == 'http');

  static Map<String, String>? _decode(String? raw) {
    final text = raw?.trim();
    if (text == null) return null;
    if (text.isEmpty) return {};
    final result = <String, String>{};
    for (final entry in text.split(',')) {
      // Preserve settings only when we can round-trip them exactly. Never
      // overwrite an opaque, quoted or escaped option list we cannot parse.
      if (!RegExp(r'^[a-zA-Z0-9_]+=[a-zA-Z0-9_.+:/ -]+$').hasMatch(entry)) {
        return null;
      }
      final equal = entry.indexOf('=');
      result[entry.substring(0, equal)] = entry.substring(equal + 1);
    }
    return result;
  }

  static Future<bool> configure({
    required Future<String?> Function(String) read,
    required Future<void> Function(String, String) write,
    required bool Function() current,
  }) async {
    try {
      final baseline = _decode(await read(option));
      if (baseline == null || !current()) return false;
      final updated = {...baseline, ..._values};
      final text = updated.entries
          .map((entry) => '${entry.key}=${entry.value}')
          .join(',');
      await write(option, text);
      final readBack = _decode(await read(option));
      return current() &&
          readBack != null &&
          updated.entries.every((entry) => readBack[entry.key] == entry.value);
    } catch (_) {
      return false;
    }
  }

  static bool engineRetry(String prefix, String text) =>
      (prefix == 'stream' || prefix.startsWith('ffmpeg')) &&
      text.toLowerCase().contains('will reconnect at');

  static bool transientFailure(String text) {
    final message = text.toLowerCase();
    if (RegExp(
            r'\b40[01346]\b|unauthori[sz]ed|forbidden|certificate|not found|permission denied')
        .hasMatch(message)) {
      return false;
    }
    return RegExp(
            r'connection reset|connection refused|connection timed out|network is unreachable|host is unreachable|no route to host|broken pipe|connection aborted|software caused connection abort|connection was closed|connection closed unexpectedly')
        .hasMatch(message);
  }

  static bool prematureEnd(Duration position, Duration duration) =>
      duration > Duration.zero &&
      duration - position > const Duration(seconds: 1);
}

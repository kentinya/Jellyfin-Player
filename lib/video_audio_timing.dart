abstract final class VideoAudioTiming {
  static const limit = 1000;
  static const step = 25;
  static const localProperty = 'file-local-options/audio-delay';

  static int? milliseconds(String? raw) {
    final seconds = double.tryParse(raw ?? '');
    if (seconds == null || !seconds.isFinite || seconds.abs() > 86400) {
      return null;
    }
    return (seconds * 1000).round();
  }

  static String signed(int ms) => '${ms > 0 ? '+' : ''}$ms ms';

  static String adjustment(int ms) =>
      ms == 0 ? '不调整（0 ms）' : '声音${ms > 0 ? '延后' : '提前'} ${ms.abs()} ms';

  static Future<bool> apply(
    int ms, {
    required bool Function() isCurrent,
    required Future<void> Function(String key, String value) write,
    required Future<String> Function(String key) read,
  }) async {
    if (ms.abs() > limit || !isCurrent()) return false;
    await write(localProperty, (ms / 1000).toStringAsFixed(3));
    if (!isCurrent()) return false;
    final reported = milliseconds(await read('audio-delay'));
    return isCurrent() && reported == ms;
  }
}

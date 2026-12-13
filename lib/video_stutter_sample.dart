import 'playback_probe.dart';

/// One snapshot plus deltas from a comparable previous snapshot. The cache
/// flag signals a player wait, not the cause of that wait.
class VideoStutterSample {
  const VideoStutterSample(this.current, {this.previous});

  final PlaybackProbe current;
  final PlaybackProbe? previous;

  String get cacheStatus {
    final waiting = _flag(current, 'paused-for-cache');
    if (waiting == null) return '未确认';
    if (!waiting) return '未因缓存暂停';
    final percent = _count(current, 'cache-buffering-state');
    return percent != null && percent <= 100 ? '正在等待缓冲 · $percent%' : '正在等待缓冲';
  }

  // Render and decode counters are independent, and may be unavailable.
  int? get renderDrops => _delta('frame-drop-count');
  int? get decoderDrops => _delta('decoder-frame-drop-count');

  int? _delta(String key) {
    final before = previous;
    if (before == null ||
        _flag(before, 'seeking') != false ||
        _flag(current, 'seeking') != false) {
      return null;
    }
    final a = _count(before, key);
    final b = _count(current, key);
    return a != null && b != null && b >= a ? b - a : null;
  }

  static int? _count(PlaybackProbe probe, String key) {
    final value = int.tryParse(probe.read(key) ?? '');
    return value != null && value >= 0 ? value : null;
  }

  static bool? _flag(PlaybackProbe probe, String key) =>
      switch (probe.read(key)?.toLowerCase()) {
        'yes' || 'true' => true,
        'no' || 'false' => false,
        _ => null,
      };
}

/// Same-session comparison of mpv's video downscaling filters.
enum VideoDownscaling {
  original(null, '默认（还原）', '恢复本次播放最初读取到的缩小设置'),
  hermite('hermite', 'Hermite', '开销较低的三次插值'),
  mitchell('mitchell', 'Mitchell', '用于比较平滑边缘与细节'),
  lanczos('lanczos', 'Lanczos', '用于对比细节和边缘振铃');

  const VideoDownscaling(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  String resolve(String original) => mpvValue ?? original;

  static VideoDownscaling? selected(
      String original, String current, VideoDownscaling lastChoice) {
    if (lastChoice.resolve(original) == current) return lastChoice;
    if (current == original) return VideoDownscaling.original;
    for (final choice in values) {
      if (choice.mpvValue == current) return choice;
    }
    return null;
  }

  static String? settingLabel(String? value) {
    if (value == null) return null;
    if (value.isEmpty) return '跟随画面放大';
    for (final choice in values) {
      if (choice.mpvValue == value) return choice.label;
    }
    return value;
  }
}

/// Local output quantization only; this is not the display's link depth.
enum VideoDithering {
  original(null, '默认（还原）', '恢复本次播放最初的抖动设置'),
  automatic('auto', '自动抖动', '由渲染器按检测到的输出精度决定'),
  off('no', '关闭抖动', '只关闭播放器的输出抖动，便于对比');

  const VideoDithering(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  String resolve(String original) => mpvValue ?? original;

  /// Distinguish the last explicit selection even when two choices resolve
  /// to the same value. If the renderer changed independently, trust it.
  static VideoDithering? selected(
      String original, String actual, VideoDithering lastChoice) {
    if (lastChoice.resolve(original) == actual) return lastChoice;
    if (actual == original) return VideoDithering.original;
    for (final choice in values) {
      if (choice.mpvValue == actual) return choice;
    }
    return null;
  }

  static String? normalize(String? value) {
    final raw = value?.trim();
    if (raw == 'no' || raw == 'auto') return raw;
    final depth = int.tryParse(raw ?? '');
    // Some builds expose integer aliases for the documented names.
    if (depth == -1) return 'no';
    if (depth == 0) return 'auto';
    return depth != null && depth > 0 ? '$depth' : null;
  }

  static String? settingLabel(String? value) => switch (normalize(value)) {
        null => null,
        'no' => '关闭',
        'auto' => '自动',
        final depth => '固定目标 $depth bit',
      };
}

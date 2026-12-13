/// Controls reconstruction of subsampled color; leaves luma scaling alone.
enum VideoChromaScaling {
  original(null, '默认（还原）', '恢复本次播放最初的色度设置'),
  bilinear('bilinear', '双线性', '低开销的色度插值'),
  ewaLanczos('ewa_lanczos', 'EWA Lanczos', '用椭圆加权方式重建彩色边缘');

  const VideoChromaScaling(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  String resolve(String original) => mpvValue ?? original;

  static String? settingLabel(String? value) => switch (value) {
        null => null,
        '' => '跟随画面放大',
        'bilinear' => '双线性',
        'ewa_lanczos' => 'EWA Lanczos',
        _ => value,
      };

  static VideoChromaScaling? selected(
      String original, String actual, VideoChromaScaling lastChoice) {
    if (lastChoice.resolve(original) == actual) return lastChoice;
    if (actual == original) return VideoChromaScaling.original;
    for (final choice in values) {
      if (choice.mpvValue == actual) return choice;
    }
    return null;
  }
}

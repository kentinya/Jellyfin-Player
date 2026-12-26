/// Controls reconstruction of subsampled color; leaves luma scaling alone.
enum VideoChromaScaling {
  original(null, '默认（还原）', '恢复本次播放最初的色度设置'),
  bilinear('bilinear', '双线性', '低开销的色度插值'),
  mitchell('mitchell', 'Mitchell', '三次插值，在边缘平滑和细节之间折中'),
  spline36('spline36', 'Spline36', '样条滤镜，比双线性保留更多边缘细节'),
  lanczos('lanczos', 'Lanczos', '分离式滤镜，保留细节，也可能出现振铃'),
  ewaLanczos('ewa_lanczos', 'EWA Lanczos', '用椭圆加权方式重建彩色边缘');

  const VideoChromaScaling(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  String resolve(String original) => mpvValue ?? original;

  static Iterable<VideoChromaScaling> choices({required bool windows}) =>
      windows ? values : const [original, bilinear, ewaLanczos];

  static String? settingLabel(String? value) {
    if (value == '') return '跟随画面放大';
    for (final choice in values) {
      if (choice.mpvValue != null && choice.mpvValue == value) {
        return choice.label;
      }
    }
    return value;
  }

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

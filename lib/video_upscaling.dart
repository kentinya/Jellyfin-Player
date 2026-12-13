/// Same-session comparison of mpv's video upscaling filters.
enum VideoUpscaling {
  original(null, '默认（还原）', '恢复这次播放最初读取到的放大设置'),
  bilinear('bilinear', '双线性', '计算开销低，用于比较性能'),
  lanczos('lanczos', 'Lanczos', '常用的放大滤镜，用于对比细节'),
  ewaLanczos('ewa_lanczos', 'EWA Lanczos', '椭圆加权采样，可能增加显卡负担');

  const VideoUpscaling(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  String resolve(String original) => mpvValue ?? original;

  static VideoUpscaling? selected(String original, String current) {
    if (current == original) return VideoUpscaling.original;
    for (final choice in values) {
      if (choice.mpvValue == current) return choice;
    }
    return null;
  }
}

/// Independent of luminance tone mapping and of the system's output mode.
enum VideoGamutMapping {
  original(null, '默认（还原）', '恢复本次播放最初的色域映射设置'),
  automatic('auto', '自动', '由播放内核选择策略'),
  perceptual('perceptual', '感知映射', '平滑压缩超出目标色域的颜色，兼顾视觉观感'),
  relative('relative', '相对色度', '适应目标白点，将超出色域的颜色压到边界'),
  desaturate('desaturate', '去饱和', '降低越界颜色的饱和度，尽量保持亮度'),
  saturation('saturation', '饱和度优先', '直接映射 RGB 通道，可能改变色相'),
  clip('clip', '硬裁剪', '按通道裁剪越界颜色，便于对照');

  const VideoGamutMapping(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  String resolve(String original) => mpvValue ?? original;

  static String? settingLabel(String? value) {
    for (final choice in values) {
      if (choice.mpvValue != null && choice.mpvValue == value) {
        return choice.label;
      }
    }
    return value;
  }
}

/// Local mpv tone mapping options for the native gpu-next renderer.
enum VideoToneMapping {
  automatic('auto', '自动（默认）', '由播放内核按当前渲染器选择'),
  bt2390('bt.2390', 'BT.2390', '使用 BT.2390 曲线压缩超出显示范围的亮度'),
  spline('spline', 'Spline', '使用样条曲线进行色调映射');

  const VideoToneMapping(this.mpvValue, this.label, this.description);

  final String mpvValue;
  final String label;
  final String description;

  static VideoToneMapping? fromEngine(String? renderer, String? option) {
    if (renderer?.trim() != 'gpu-next') return null;
    for (final choice in values) {
      if (choice.mpvValue == option?.trim()) return choice;
    }
    return null;
  }
}

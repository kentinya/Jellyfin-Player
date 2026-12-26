/// Local mpv tone mapping options for the native gpu-next renderer.
enum VideoToneMapping {
  original(null, '默认（还原）', '撤销手动色调映射，恢复此前设置'),
  automatic('auto', '自动（默认）', '由播放内核按当前渲染器选择'),
  bt2390('bt.2390', 'BT.2390', '使用 BT.2390 曲线压缩超出显示范围的亮度'),
  spline('spline', 'Spline', '使用样条曲线进行色调映射'),
  bt2446a('bt.2446a', 'BT.2446A', '实验对比：ITU-R BT.2446 方法 A，用于 HDR 转 SDR'),
  st2094_40('st2094-40', 'ST 2094-40', '实验对比：利用 HDR10+ 动态元数据进行映射');

  const VideoToneMapping(this.mpvValue, this.label, this.description);

  final String? mpvValue;
  final String label;
  final String description;

  static String? settingLabel(String? value) {
    for (final choice in values) {
      if (choice.mpvValue != null && choice.mpvValue == value) {
        return choice.label;
      }
    }
    return value;
  }
}

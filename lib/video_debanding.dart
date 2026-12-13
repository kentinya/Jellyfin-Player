/// Live control of the renderer's debanding filter, not the display dither.
enum VideoDebanding {
  off('no', '关闭去色带', '保留原有渐变、纹理与颗粒'),
  on('yes', '开启去色带', '减轻渐变断层，也可能弱化细纹理');

  const VideoDebanding(this.mpvValue, this.label, this.description);

  final String mpvValue;
  final String label;
  final String description;

  static VideoDebanding? fromEngine(String? value) => switch (value) {
        'yes' => on,
        'no' => off,
        _ => null,
      };
}

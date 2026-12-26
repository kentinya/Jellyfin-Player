import 'playback_probe.dart';
import 'video_picture_geometry.dart';

/// Produces a shareable snapshot from renderer readback only. Do not pass
/// media metadata, request headers, file paths, or the saved preset to it.
String formatVideoPictureDiagnostic({
  required PlaybackProbe probe,
  bool nativeSurface = false,
  String? tone,
  String? gamut,
  String? scale,
  String? downscale,
  String? chroma,
  String? deband,
  String? dither,
}) {
  final safeText = RegExp(r'^[A-Za-z0-9\u3400-\u9FFF_ .()（）-]{1,48}$');
  String safe(String? value) =>
      value != null && safeText.hasMatch(value) ? value : '未读取';
  String count(String key) {
    final value = int.tryParse(probe.read(key) ?? '');
    return value == null || value < 0 ? '未读取' : '$value';
  }

  final geometry = VideoPictureGeometry(probe, nativeSurface: nativeSurface);
  return [
    'Jellyfin Cinema · 画质诊断',
    '渲染器：${safe(probe.read('current-vo'))}',
    'HDR 色调映射：${safe(tone)}',
    '色域映射：${safe(gamut)}',
    '解码尺寸：${geometry.decoded ?? '未读取'}',
    '缩放前尺寸：${geometry.rendererInput ?? '未读取'}',
    '视频画面区域（不含窗口留黑）：${geometry.rendered ?? '未读取'}',
    '播放器缩放：${geometry.scaling ?? '未确认'}',
    '画面放大：${safe(scale)}',
    '画面缩小：${safe(downscale)}',
    '色度重建：${safe(chroma)}',
    '去色带：${safe(deband)}',
    '输出抖动：${safe(dither)}',
    '渲染目标传递函数：${safe(probe.renderTransfer)}',
    '渲染丢帧（累计）：${count('frame-drop-count')}',
    '解码丢帧（累计）：${count('decoder-frame-drop-count')}',
    '注：渲染目标不等于显示设备实际接收的信号。',
  ].join('\n');
}

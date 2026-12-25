import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_media3_diagnostics.dart';

void main() {
  test('manual Media3 software distinguishes a system codec from an extension', () {
    MobileMedia3Diagnostics soft(String name) => MobileMedia3Diagnostics.fromState({
      'videoSoftwareMode': true,
      'videoHardware': false,
      'videoDecoderName': name,
    });
    expect(soft('c2.android.av1.decoder').values['视频解码方式'], 'Android 系统软解');
    expect(soft('libdav1d').values['视频解码方式'], 'Media3 软解扩展');
    expect(soft('libvpx1.15.2').values['安卓视频表面'], 'Media3 软解扩展 → SurfaceView');
  });
  test('normal direct playback reports Media3 values, not an assumed Dolby path', () {
    final fields = MobileMedia3Diagnostics.fromState({
      'videoCodec': 'video/hevc',
      'videoDecoderName': 'c2.qti.hevc.decoder',
      'videoHardware': true,
      'videoFrameRate': 23.976,
      'decoderTransfer': 'sdr',
      'decoderStandard': 'bt709',
      'videoDroppedBuffers': 0,
      'bufferedMs': 7250,
      'dolby': false,
    }).values;
    expect(fields['播放器内核'], 'Media3 / ExoPlayer');
    expect(fields['视频解码器'], 'c2.qti.hevc.decoder');
    expect(fields['当前硬解'], '硬件解码');
    expect(fields['视频编码'], 'HEVC');
    expect(fields['解码后色彩（MediaCodec）'], 'SDR · BT.709');
    expect(fields['解码视频丢帧'], '0');
    expect(fields['已缓冲播放时长（Media3）'], '7.3 秒');
    expect(fields['屏幕实际输出'], '未回读');
    expect(fields['安卓视频表面'], isNot(contains('杜比')));
    expect(fields.keys.any((key) => key.contains('mpv')), isFalse);
  });

  test('no metric is invented; PQ submission is different from decoder colors', () {
    final fields = MobileMedia3Diagnostics.fromState({
      'videoDecoderName': 'https://example.test/?token=secret',
      'videoDroppedBuffers': -1,
      'decoderTransfer': 'sdr',
      'pqSurfaceSubmitted': true,
    }).values;
    expect(fields.containsKey('视频解码器'), isFalse);
    expect(fields.containsKey('解码视频丢帧'), isFalse);
    expect(fields.containsKey('当前硬解'), isFalse);
    expect(fields['解码后色彩（MediaCodec）'], 'SDR');
    expect(fields['安卓视频表面'], '应用提交 BT.2020 PQ（10 位）');
    expect(fields['屏幕实际输出'], '未回读');
  });

  test('caption submission is distinguishable from SDR caption fallback', () {
    String? captionMode(String mode) =>
        MobileMedia3Diagnostics.fromState({'captionRendering': mode})
            .values['当前字幕渲染'];

    expect(captionMode('hdr'), '已提交 HDR 字幕图层');
    expect(captionMode('hdrPq'), '已提交 PQ 字幕图层');
    expect(captionMode('hdrFallback'), 'HDR 视频 · 普通字幕图层');
    expect(captionMode('system'), 'Android 系统字幕样式');
    expect(captionMode('bitmap'), '图片字幕 · Media3 原样显示');
    expect(captionMode('none'), '此刻没有主字幕');
    expect(captionMode('unknown'), isNull);
    expect(
        MobileMedia3Diagnostics.fromState(
            {'captionRendering': 'hdrPq', 'captionTargetNits': 300})
            .values['当前字幕渲染'],
        '已提交 PQ 字幕图层 · 300 尼特目标');
  });
}

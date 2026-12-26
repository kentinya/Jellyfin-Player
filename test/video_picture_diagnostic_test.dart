import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/video_picture_diagnostic.dart';

void main() {
  test('reports measured options and keeps render target distinct from screen',
      () {
    final text = formatVideoPictureDiagnostic(
      probe: const PlaybackProbe({
        'current-vo': 'gpu-next',
        'video-target-params/gamma': 'pq',
        'frame-drop-count': '0',
        'decoder-frame-drop-count': '5',
      }),
      tone: '自动（默认）',
      gamut: '感知映射',
      scale: 'ewa_lanczos',
      downscale: 'Mitchell',
      chroma: '跟随画面放大',
      deband: '开启',
      dither: '自动',
    );
    expect(text, contains('渲染器：gpu-next'));
    expect(text, contains('HDR 色调映射：自动（默认）'));
    expect(text, contains('色域映射：感知映射'));
    expect(text, contains('画面放大：ewa_lanczos'));
    expect(text, contains('画面缩小：Mitchell'));
    expect(text, contains('色度重建：跟随画面放大'));
    expect(text, contains('渲染目标传递函数：PQ (ST 2084)'));
    expect(text, contains('渲染丢帧（累计）：0'));
    expect(text, contains('解码丢帧（累计）：5'));
    expect(text, contains('渲染目标不等于'));
  });

  test('omits private fields and does not guess missing reads', () {
    final text = formatVideoPictureDiagnostic(
      probe: const PlaybackProbe({
        'path': 'https://example.test/secret?token=keep-private',
        'media-title': 'Private title',
        'current-vo': 'C:\\Secret\\file.mkv',
        'video-target-params/gamma': 'auto',
        'frame-drop-count': '-1',
      }),
      scale: 'abc\nkey: token',
    );
    expect(text, isNot(contains('Private')));
    expect(text, isNot(contains('Secret')));
    expect(text, isNot(contains('token')));
    expect(text, contains('画面放大：未读取'));
    expect(text, contains('色域映射：未读取'));
    expect(text, contains('渲染目标传递函数：未读取'));
    expect(text, contains('渲染丢帧（累计）：未读取'));
  });
}

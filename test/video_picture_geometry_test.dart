import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/video_picture_geometry.dart';

const baseline = {
  'current-vo': 'gpu-next',
  'video-dec-params/w': '1920',
  'video-dec-params/h': '1080',
  'video-out-params/w': '1920',
  'video-out-params/h': '1080',
  'video-out-params/rotate': '0',
  'osd-dimensions/w': '1920',
  'osd-dimensions/h': '1200',
  'osd-dimensions/par': '1.000000',
  'osd-dimensions/ml': '0',
  'osd-dimensions/mr': '0',
  'osd-dimensions/mt': '60',
  'osd-dimensions/mb': '60',
};

VideoPictureGeometry geometry(Map<String, String> patch,
        {bool native = true}) =>
    VideoPictureGeometry(PlaybackProbe({...baseline, ...patch}),
        nativeSurface: native);

void main() {
  test('letterbox does not count as upscaling', () {
    final measured = geometry({});
    expect(measured.decoded, '1920 × 1080');
    expect(measured.rendererInput, '1920 × 1080');
    expect(measured.rendered, '1920 × 1080');
    expect(measured.scaling, '1:1');
  });

  test('reports magnification and reduction from renderer input', () {
    expect(
        geometry({'osd-dimensions/w': '3840', 'osd-dimensions/h': '2280'})
            .scaling,
        '放大');
    expect(
        geometry({'osd-dimensions/w': '1280', 'osd-dimensions/h': '840'})
            .scaling,
        '缩小');
    expect(
        geometry({'osd-dimensions/w': '1280', 'osd-dimensions/h': '2280'})
            .scaling,
        '横向缩小、纵向放大');
  });

  test('handles rotated and cropped frames without changing decoded size', () {
    final measured = geometry({
      'video-out-params/crop-w': '1600',
      'video-out-params/crop-h': '900',
      'video-out-params/rotate': '90',
      'osd-dimensions/w': '900',
      'osd-dimensions/h': '1720',
    });
    expect(measured.decoded, '1920 × 1080');
    expect(measured.rendererInput, '900 × 1600');
    expect(measured.scaling, '1:1');
  });

  test('unknown or clipped geometry does not claim a scale direction', () {
    for (final patch in [
      {'osd-dimensions/ml': ''},
      {'osd-dimensions/mb': '-4'},
      {'osd-dimensions/par': '1.25'},
      {'osd-dimensions/w': '0'},
      {'osd-dimensions/mt': '1140'},
      {'video-out-params/crop-w': '1600'},
      {'video-out-params/rotate': '45'},
      {'current-vo': 'libmpv'},
    ]) {
      expect(geometry(patch).scaling, isNull, reason: '$patch');
    }
    expect(geometry({}, native: false).scaling, isNull);
  });
}

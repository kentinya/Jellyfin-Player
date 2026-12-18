import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_diagnostics.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_surface_options.dart';

void main() {
  test('P5 SDR software is opt-in and still needs a Dolby frame', () {
    final options = nativeHdrOptions(
      const MobileHdrSurfaceHandle(1, 1280, 720),
      dolby5ToSdr: true,
      allowDolby5Software: true,
    );
    expect(options, contains(('hwdec-software-fallback', 'yes')));
    bool validate(String matrix) => isDolby5SdrOutput(
          renderer: 'gpu-next',
          decoder: 'no',
          matrix: matrix,
          profile: '5',
          targetGamma: 'srgb',
          targetPrimaries: 'bt.709',
          allowSoftware: true,
        );
    expect(validate('dolbyvision'), true);
    expect(validate('bt.2020-ncl'), false);
  });

  test('P5 requires frame RPU and SDR output on the GPU surface', () {
    final options = nativeHdrOptions(
        const MobileHdrSurfaceHandle(12, 1920, 1080),
        dolby5ToSdr: true);
    expect(options.last, ('vo', 'gpu-next'));
    expect(options, contains(('hwdec', 'mediacodec-copy')));
    expect(options, contains(('target-trc', 'srgb')));
    expect(options, isNot(contains(('vo', 'mediacodec_embed'))));
    bool ready(
            {String matrix = 'dolbyvision',
            String profile = '5',
            String gamma = 'srgb',
            String renderer = 'gpu-next',
            String decoder = 'mediacodec-copy',
            String primary = 'bt.709'}) =>
        isDolby5SdrOutput(
            renderer: renderer,
            decoder: decoder,
            matrix: matrix,
            profile: profile,
            targetGamma: gamma,
            targetPrimaries: primary);
    expect(ready(), true);
    expect(ready(matrix: 'bt.2020-ncl'), false);
    expect(ready(profile: ''), true);
    expect(ready(profile: '8'), false);
    expect(ready(gamma: 'pq'), false);
    expect(ready(renderer: 'gpu'), false);
    expect(ready(decoder: 'no'), false);
    expect(ready(primary: 'bt.2020'), false);
  });

  test('native AV1 and VP9 use their own hardware codec selectors', () {
    const handle = MobileHdrSurfaceHandle(1, 1280, 720);
    expect(nativeHdrOptions(handle, codec: 'av1'),
        contains(('hwdec-codecs', 'av1')));
    expect(nativeHdrOptions(handle, codec: 'vp9'),
        contains(('hwdec-codecs', 'vp9')));
  });

  test('only accepts a bounded positive Android surface handle', () {
    expect(MobileHdrSurfaceHandle.parse({'window': 0, 'width': 9, 'height': 9}),
        isNull);
    expect(
        MobileHdrSurfaceHandle.parse({'window': '23', 'width': 9, 'height': 9}),
        isNull);
    expect(
        MobileHdrSurfaceHandle.parse({'window': 23, 'width': 0, 'height': 4}),
        isNull);
    expect(
        MobileHdrSurfaceHandle.parse(
            {'window': 23, 'width': 20000, 'height': 4}),
        isNull);
    final valid = MobileHdrSurfaceHandle.parse(
      {'window': 4294967320, 'width': 1280, 'height': 720},
    )!;
    expect(valid.window, 4294967320);
    expect(valid.width, 1280);
  });

  test(
      'configures wid before native video output, never selecting texture or copyback',
      () {
    final writes =
        nativeHdrOptions(const MobileHdrSurfaceHandle(53, 1280, 720));
    expect(writes, [
      ('vo', 'null'),
      ('android-surface-size', '1280x720'),
      ('wid', '53'),
      ('hwdec', 'mediacodec'),
      ('hwdec-codecs', 'hevc'),
      ('vo', 'mediacodec_embed'),
    ]);
    expect(isNativeHdrPath('mediacodec_embed', 'mediacodec'), isTrue);
    expect(isNativeHdrPath('gpu', 'mediacodec'), isFalse);
    expect(isNativeHdrPath('mediacodec_embed', 'mediacodec-copy'), isFalse);
    expect(isNativeHdrPath('mediacodec_embed', ''), isFalse);
  });

  test('native SurfaceView label never promotes the display status to verified',
      () {
    const native = MobileHdrDiagnostics(
      surface: MobileHdrSurfacePath.nativeDirect,
      decoderGamma: 'pq',
    );
    expect(native.rows['安卓视频表面'], contains('SurfaceView'));
    expect(native.rows['屏幕实际输出'], startsWith('未确认'));
    expect(const MobileHdrDiagnostics().rows['安卓视频表面'], contains('Flutter 纹理'));
  });
}

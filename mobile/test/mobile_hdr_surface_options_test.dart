import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_diagnostics.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_surface_options.dart';

void main() {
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
      ('vid', 'auto'),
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

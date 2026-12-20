import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';

void main() {
  test('HDR mode is selected from the display capabilities and source', () {
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv84, true, {2, 3}), ['hlg', 'pq', 'sdr']);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv81, true, {1, 2}), ['pq', 'sdr']);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv5, true, {}), ['sdr']);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv82, true, {2, 3}), ['sdr']);
    expect(mobileProcessedDisplayModes(null, false, {2, 3}), ['sdr']);
  });

  test('local P5 uses copy without picture filters and can choose an SDR window', () {
    expect(mobileVidzerUsesDirectDecode(MobileHdrSourceKind.dv5,
        requested: true), isFalse);
    expect(mobileVidzerUsesDirectDecode(MobileHdrSourceKind.dv81,
        requested: true), isTrue);
    expect(mobileVidzerUsesDirectDecode(MobileHdrSourceKind.dv81,
        requested: false), isFalse);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv5, true, {2, 3}),
        ['pq', 'hlg', 'sdr']);
    expect(MobileDolbyQuality.acceptsProcessedFrame(5, 'libmpv',
        'mediacodec-copy', 'p010le', 'bt.2020-ncl'), isFalse);
  });

  test('the direct decoder verifier still rejects missing Dolby data', () {
    bool accepts(String mode, String profile) => MobileDolbyQuality
        .acceptsProcessedFrame(5, 'libmpv', mode, 'mediacodec', profile,
            directDecode: true);
    expect(accepts('mediacodec', 'dolbyvision'), isTrue);
    expect(accepts('mediacodec-copy', 'dolbyvision'), isFalse);
    expect(accepts('mediacodec', ''), isFalse);
  });

  test('P5 and P8.1 need real Dolby frame metadata, not a fixed buffer name', () {
    bool accepts(int profile, String matrix) =>
        MobileDolbyQuality.acceptsProcessedFrame(
          profile, 'libmpv', 'mediacodec-copy', 'yuv420p12le', matrix,
          trustDolbyFrameMetadata: true,
        );
    expect(accepts(8, 'dolbyvision'), isTrue);
    expect(accepts(8, 'bt.2020-ncl'), isFalse);
    expect(accepts(5, 'dolbyvision'), isTrue);
    expect(accepts(5, 'bt.2020-ncl'), isFalse);
    expect(accepts(5, ''), isFalse);
  });

  test('P5 copy rejects rendered frames without Dolby metadata', () {
    bool accepts(String profile, String mode, String pixels) =>
        MobileDolbyQuality.acceptsProcessedFrame(5, 'libmpv', mode, pixels, profile);
    expect(accepts('dolbyvision', 'mediacodec-copy', 'p010le'), isTrue);
    expect(accepts('', 'mediacodec-copy', 'p010le'), isFalse);
    expect(accepts('bt.2020-ncl', 'mediacodec-copy', 'p010le'), isFalse);
    expect(MobileDolbyQuality.acceptsProcessedFrame(8, 'libmpv',
        'mediacodec-copy', 'p010le', 'dolbyvision'), isTrue);
    expect(accepts('dolbyvision', 'mediacodec', 'p010le'), isFalse);
    expect(accepts('dolbyvision', 'mediacodec-copy', 'nv12'), isFalse);
  });
}

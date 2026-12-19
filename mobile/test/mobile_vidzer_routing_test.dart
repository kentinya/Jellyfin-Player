import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';

void main() {
  test('HDR mode is selected from the display capabilities and source', () {
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv84, true, {2, 3}), ['hlg', 'pq']);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv81, true, {1, 2}), ['pq']);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv5, true, {}), ['sdr']);
    expect(mobileProcessedDisplayModes(MobileHdrSourceKind.dv82, true, {2, 3}), ['sdr']);
    expect(mobileProcessedDisplayModes(null, false, {2, 3}), ['sdr']);
  });

  test('P5 copy rejects rendered frames without Dolby metadata', () {
    bool accepts(String profile, String mode, String pixels) =>
        MobileDolbyQuality.acceptsProcessedFrame(5, 'libmpv', mode, pixels, profile);
    expect(accepts('5', 'mediacodec-copy', 'p010le'), isTrue);
    expect(accepts('', 'mediacodec-copy', 'p010le'), isFalse);
    expect(accepts('8', 'mediacodec-copy', 'p010le'), isFalse);
    expect(accepts('5', 'mediacodec', 'p010le'), isFalse);
    expect(accepts('5', 'mediacodec-copy', 'nv12'), isFalse);
  });
}

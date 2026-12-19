import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';

void main() {
  test('HDR quality accepts only a matching 10-bit compatible base on mpv copy', () {
    bool accepts(MobileHdrFormat base, String transfer,
        {String vo = 'libmpv', String hwdec = 'mediacodec-copy',
        String pix = 'p010le'}) =>
        MobileDolbyQuality.acceptsFrame(base, vo, hwdec, transfer, pix);

    expect(accepts(MobileHdrFormat.hdr10, 'pq'), isTrue);
    expect(accepts(MobileHdrFormat.hlg, 'hlg'), isTrue);
    expect(accepts(MobileHdrFormat.hdr10, 'hlg'), isFalse);
    expect(accepts(MobileHdrFormat.hdr10, 'pq', pix: 'nv12'), isFalse);
    expect(accepts(MobileHdrFormat.hdr10, 'pq', vo: 'gpu'), isFalse);
    expect(accepts(MobileHdrFormat.hdr10, 'pq', hwdec: 'no'), isFalse);
    expect(accepts(MobileHdrFormat.dolby5, 'pq'), isFalse);
    expect(accepts(MobileHdrFormat.sdrBase, 'bt.1886'), isFalse);
  });
}

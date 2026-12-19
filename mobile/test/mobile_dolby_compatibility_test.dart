import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_compatibility.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';

void main() {
  test('P7 and P8 route only to their respective compatibility layers', () {
    expect(mobileDolbyCompatibleBase(MobileHdrSourceKind.dv7), MobileHdrFormat.hdr10);
    expect(mobileDolbyCompatibleBase(MobileHdrSourceKind.dv81), MobileHdrFormat.hdr10);
    expect(mobileDolbyCompatibleBase(MobileHdrSourceKind.dv82), MobileHdrFormat.sdrBase);
    expect(mobileDolbyCompatibleBase(MobileHdrSourceKind.dv84), MobileHdrFormat.hlg);
    expect(mobileDolbyCompatibleBase(MobileHdrSourceKind.dv5), isNull);
    expect(mobileDolbyCompatibleBase(MobileHdrSourceKind.hdr10), isNull);
  });

  test('rejects another edition or a contradictory layer', () {
    bool allowed(String id, MobileHdrRoute fallback) => isSameEditionDolbyBase(
          originalId: 'one',
          originalRoute: const MobileHdrRoute(MobileHdrSourceKind.dv81, MobileHdrFormat.dolby8),
          fallbackId: id,
          fallbackRoute: fallback,
        );
    const hdr10 = MobileHdrRoute(MobileHdrSourceKind.dv81, MobileHdrFormat.hdr10);
    expect(allowed('one', hdr10), isTrue);
    expect(allowed('two', hdr10), isFalse);
    expect(allowed('one', const MobileHdrRoute(MobileHdrSourceKind.dv81, MobileHdrFormat.hlg)), isFalse);
    expect(allowed('one', const MobileHdrRoute(MobileHdrSourceKind.dv84, MobileHdrFormat.hdr10)), isFalse);
  });
}

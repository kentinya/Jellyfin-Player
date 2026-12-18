import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_output_badge.dart';

void main() {
  test('only output transfer plus proven DV selects Dolby Vision', () {
    final from = MobileOutputSignal.fromTransfer;
    expect(from('smpte2084'), MobileOutputSignal.hdr);
    expect(from('HLG'), MobileOutputSignal.hdr);
    expect(from('pq', nativeDolby: true), MobileOutputSignal.dolbyVision);
    expect(from('bt.1886', nativeDolby: true), MobileOutputSignal.sdr);
    expect(from(null, nativeDolby: true), isNull);
    expect(from('Dolby Vision Profile 8.1'), isNull);
  });

  testWidgets('top-left indication is brief, noninteractive and not repeated',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 500);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final output = MobileOutputBadgeController();
    addTearDown(output.dispose);
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          Positioned.fill(
              child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
          )),
          MobileOutputBadge(controller: output),
        ]),
      ),
    ));
    expect(find.text('HDR'), findsNothing);
    output.observe(MobileOutputSignal.hdr);
    await tester.pump(const Duration(milliseconds: 170));
    final badge = find.text('HDR');
    expect(badge, findsOneWidget);
    expect(tester.getTopLeft(badge).dx, lessThan(60));
    expect(tester.getTopLeft(badge).dy, lessThan(100));
    await tester.tapAt(tester.getCenter(badge));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 2));
    output.observe(MobileOutputSignal.hdr);
    await tester.pump(const Duration(milliseconds: 500));
    expect(badge, findsNothing);

    output.observe(null);
    output.observe(MobileOutputSignal.hdr);
    await tester.pump();
    expect(badge, findsNothing);
    output.observe(MobileOutputSignal.sdr);
    output.observe(MobileOutputSignal.dolbyVision);
    await tester.pump();
    expect(find.text('杜比视界'), findsOneWidget);
    output.observe(MobileOutputSignal.sdr);
    await tester.pump();
    expect(find.text('杜比视界'), findsNothing);
  });
}

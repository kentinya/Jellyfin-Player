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

  testWidgets('top-left sliding indication is brief, noninteractive and not repeated', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 500);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final output = MobileOutputBadgeController();
    addTearDown(output.dispose);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                ),
              ),
              MobileOutputBadge(controller: output),
            ],
          ),
        ),
      ),
    );
    expect(find.text('HDR'), findsNothing);
    output.observe(MobileOutputSignal.hdr);
    await tester.pump();
    final badge = find.text('HDR');
    double opacity(Finder label) => tester
        .widget<FadeTransition>(
          find.ancestor(of: label, matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;
    expect(opacity(badge), 0);
    final outsideX = tester.getTopLeft(badge).dx;
    expect(outsideX, lessThan(0));
    await tester.pump(const Duration(milliseconds: 190));
    expect(opacity(badge), allOf(greaterThan(.2), lessThan(.8)));
    await tester.pump(const Duration(milliseconds: 190));
    expect(opacity(badge), 1);
    expect(badge, findsOneWidget);
    expect(tester.getTopLeft(badge).dx, allOf(greaterThan(outsideX), lessThan(60)));
    expect(tester.widget<Text>(badge).style?.fontSize, 16);
    expect(tester.getTopLeft(badge).dy, lessThan(100));
    await tester.tapAt(tester.getCenter(badge));
    expect(taps, 1);
    await tester.pump(const Duration(milliseconds: 2020));
    output.observe(MobileOutputSignal.hdr);
    await tester.pump(const Duration(milliseconds: 260));
    expect(opacity(badge), allOf(greaterThan(.2), lessThan(.8)));
    expect(tester.getTopLeft(badge).dx, lessThan(20));
    await tester.pumpAndSettle();
    expect(badge, findsNothing);

    output.observe(null);
    output.observe(MobileOutputSignal.hdr);
    await tester.pump();
    expect(badge, findsNothing);
    output.observe(MobileOutputSignal.sdr);
    output.observe(MobileOutputSignal.dolbyVision);
    await tester.pump();
    expect(find.text('杜比视界'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 380));
    output.observe(MobileOutputSignal.sdr);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(opacity(find.text('杜比视界')), allOf(greaterThan(.2), lessThan(.8)));
    await tester.pumpAndSettle();
    expect(find.text('杜比视界'), findsNothing);
  });

  testWidgets('the same HDR signal is ignored until the picture is presented', (tester) async {
    final output = MobileOutputBadgeController(waitForPicture: true);
    addTearDown(output.dispose);
    output.observe(MobileOutputSignal.hdr);
    await tester.pump(const Duration(seconds: 4));
    expect(output.value, isNull);
    output.picturePresented();
    output.observe(MobileOutputSignal.hdr);
    expect(output.value, MobileOutputSignal.hdr);
    await tester.pump(const Duration(milliseconds: 2400));
    expect(output.value, isNull);
  });

  testWidgets('reduced motion keeps the badge static', (tester) async {
    final output = MobileOutputBadgeController();
    addTearDown(output.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Stack(children: [MobileOutputBadge(controller: output)]),
        ),
      ),
    );
    output.observe(MobileOutputSignal.hdr);
    await tester.pump();
    expect(find.text('HDR'), findsOneWidget);
    expect(find.byType(AnimatedSwitcher), findsNothing);
    output.observe(MobileOutputSignal.sdr);
    await tester.pump();
    expect(find.text('HDR'), findsNothing);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_panel.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_quality.dart';

void main() {
  testWidgets('phone picture panel can apply a preset and restore exact values',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const original = (width: 1280, height: 720);
    const target = (width: 960, height: 540);
    final baseline = {
      'current-vo': 'gpu',
      'options/scale': 'bilinear',
      'options/dscale': '',
      'options/cscale': '',
      'options/deband': 'no',
      'options/dither-depth': 'auto',
    };
    final values = Map.of(baseline);
    final sizes = <MobilePictureSize>[];
    final tuning = MobilePictureQuality(
        current: () => true,
        read: (key) async => values[key] ?? '',
        write: (key, value) async {
          values[key] = value;
        },
        originalSize: () => original,
        targetSize: () => target,
        resize: (size) async {
          sizes.add(size);
          return true;
        });
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: MobilePicturePanel(tuning: tuning))));
    await tester.pumpAndSettle();
    expect(find.text('缩小'), findsOneWidget);
    expect(find.text('输出抖动'), findsOneWidget);
    await tester.tap(find.text('细节'));
    await tester.pumpAndSettle();
    expect(values['options/scale'], 'ewa_lanczos');
    expect(values['options/deband'], 'yes');
    expect(sizes, [target]);
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(values, baseline);
    expect(sizes, [target, original]);
    expect(tester.takeException(), isNull);
  });
}

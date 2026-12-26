import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_output_settings.dart';

void main() {
  test(
      'legacy server transcode flag is ignored and both output settings survive',
      () {
    expect(const MobileVideoOutputSettings().encode(), '00');
    expect(MobileVideoOutputSettings.decode('101').encode(), '10');
    expect(MobileVideoOutputSettings.decode('011').encode(), '01');
    expect(MobileVideoOutputSettings.decode('11').encode(), '11');
    expect(MobileVideoOutputSettings.decode('bad').encode(), '00');
    expect(MobileVideoOutputSettings.decode('').encode(), '00');
  });

  test('stores a valid HDR calibration and ignores invalid stored values', () {
    const settings = MobileVideoOutputSettings(
      pictureProcessing: true,
      sdrToHdr: true,
      hdrPeakOverrideNits: 850,
    );
    expect(settings.encode(), '11:850');
    expect(
        MobileVideoOutputSettings.decode(settings.encode()).hdrPeakOverrideNits,
        850);
    for (final invalid in ['', '-1', '0', '9', '10001', '850.5', '0x500']) {
      expect(MobileVideoOutputSettings.decode('11:$invalid').encode(), '11');
    }
  });

  test('refresh matching is opt-in and coexists with the HDR calibration', () {
    expect(MobileVideoOutputSettings.decode('111').matchRefreshRate, isFalse);
    expect(
        MobileVideoOutputSettings.decode('11:850').matchRefreshRate, isFalse);
    final settings = MobileVideoOutputSettings.decode('11:850;refresh');
    expect(settings.matchRefreshRate, isTrue);
    expect(settings.hdrPeakOverrideNits, 850);
    expect(settings.encode(), '11:850;refresh');
  });

  testWidgets('settings page validates, saves and clears HDR calibration',
      (tester) async {
    MobileVideoOutputSettings? saved;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          saved = await Navigator.of(context).push<MobileVideoOutputSettings>(
            MaterialPageRoute(
              builder: (_) => MobileVideoOutputSettingsPage(
                initial: saved ?? const MobileVideoOutputSettings(),
              ),
            ),
          );
        },
        child: const Text('打开'),
      );
    })));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('普通原片默认优先使用 Media3'), findsOneWidget);
    await tester.tap(find.text('开启画质处理'));
    await tester.tap(find.text('SDR 转 HDR'));
    await tester.ensureVisible(find.text('匹配视频刷新率'));
    await tester.tap(find.text('匹配视频刷新率'));
    await tester.ensureVisible(find.byType(TextFormField));
    await tester.enterText(find.byType(TextFormField), '10001');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10–10000 之间'), findsOneWidget);
    expect(saved, isNull);
    await tester.enterText(find.byType(TextFormField), '850');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved?.encode(), '11:850;refresh');

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('850'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved?.encode(), '11;refresh');
  });
}

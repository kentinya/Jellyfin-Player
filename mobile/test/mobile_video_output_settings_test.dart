import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_output_settings.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_surface_options.dart';

void main() {
  test('both switches use mpv hardware copy with SDR intermediate for PQ bridge', () {
    final options = mpvPictureToHdrOptions(
      const MobileHdrSurfaceHandle(21, 1920, 1080),
      [('scale', 'lanczos')],
    );
    final values = Map<String, String>.fromEntries(
      options.map((pair) => MapEntry(pair.$1, pair.$2)),
    );
    expect(values['wid'], '21');
    expect(values['vo'], 'gpu');
    expect(values['gpu-context'], 'android');
    expect(values['hwdec'], 'mediacodec-copy');
    expect(values['hwdec-software-fallback'], 'no');
    expect(values['scale'], 'lanczos');
    expect(values['target-prim'], 'bt.709');
    expect(values['target-trc'], 'bt.1886');
  });

  test('legacy server transcode flag is ignored and both output settings survive', () {
    expect(const MobileVideoOutputSettings().encode(), '00');
    expect(MobileVideoOutputSettings.decode('101').encode(), '10');
    expect(MobileVideoOutputSettings.decode('011').encode(), '01');
    expect(MobileVideoOutputSettings.decode('11').encode(), '11');
    expect(MobileVideoOutputSettings.decode('bad').encode(), '00');
  });

  test('libmpv SDR to HDR permits explicitly selected software decoding', () {
    final options = mpvPictureToHdrOptions(
      const MobileHdrSurfaceHandle(21, 1920, 1080),
      const [],
      manualSoftware: true,
    );
    expect(options, contains(('hwdec', 'no')));
    expect(options, contains(('hwdec-software-fallback', 'yes')));
  });

  testWidgets('settings page returns both switches after Save', (tester) async {
    MobileVideoOutputSettings? saved;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          saved = await Navigator.of(context).push<MobileVideoOutputSettings>(
            MaterialPageRoute(
              builder: (_) => const MobileVideoOutputSettingsPage(
                initial: MobileVideoOutputSettings(),
              ),
            ),
          );
        },
        child: const Text('打开'),
      );
    })));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('关闭画质处理时优先使用 Media3'), findsOneWidget);
    await tester.tap(find.text('开启画质处理'));
    await tester.tap(find.text('SDR 转 HDR'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved?.encode(), '11');
  });
}

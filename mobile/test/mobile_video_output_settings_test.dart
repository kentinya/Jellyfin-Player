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

  test('server transcode is off by default and keeps the existing saved flag', () {
    expect(const MobileVideoOutputSettings().allowServerTranscode, isFalse);
    expect(MobileVideoOutputSettings.decode('10').allowServerTranscode, isFalse);
    expect(MobileVideoOutputSettings.decode('101').allowServerTranscode, isTrue);
    expect(const MobileVideoOutputSettings(allowServerTranscode: true).encode(), '001');
  });

  test('defaults to surface and enables pixel processing only on opt-in', () {
    const defaults = MobileVideoOutputSettings();
    expect(defaults.pathFor(sdrSource: true), MobileVideoOutputPath.directSurface);
    expect(defaults.pathFor(sdrSource: false), MobileVideoOutputPath.directSurface);

    const quality = MobileVideoOutputSettings(pictureProcessing: true);
    expect(quality.pathFor(sdrSource: true), MobileVideoOutputPath.pictureProcessing);
    expect(quality.pathFor(sdrSource: false), MobileVideoOutputPath.pictureProcessing);

    const hdr = MobileVideoOutputSettings(sdrToHdr: true);
    expect(hdr.pathFor(sdrSource: true), MobileVideoOutputPath.sdrToHdr);
    expect(hdr.pathFor(sdrSource: false), MobileVideoOutputPath.directSurface);
    const both = MobileVideoOutputSettings(pictureProcessing: true, sdrToHdr: true);
    expect(both.pathFor(sdrSource: true), MobileVideoOutputPath.pictureProcessingToHdr);
    expect(both.pathFor(sdrSource: false), MobileVideoOutputPath.pictureProcessing);
    expect(MobileVideoOutputSettings.decode(both.encode()).encode(), '11');
    expect(MobileVideoOutputSettings.decode('bad').encode(), '00');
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
    expect(find.text('默认使用 Android 原生直出'), findsOneWidget);
    await tester.tap(find.text('开启画质处理'));
    await tester.tap(find.text('SDR 转 HDR'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved?.encode(), '11');
  });
}

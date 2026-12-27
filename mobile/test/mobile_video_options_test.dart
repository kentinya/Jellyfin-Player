import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_player_panel.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_options.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/video_chapters.dart';
import 'package:jellyfin_universal_player/video_segments.dart';

void main() {
  test('Playback timestamps include hours only when needed', () {
    expect(mobilePlaybackClock(const Duration(seconds: 72)), '01:12');
    expect(mobilePlaybackClock(const Duration(seconds: 3672)), '1:01:12');
  });

  testWidgets('Options select speed, current-file chapter and an eligible skip',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final seeks = <Duration>[];
    double chosenRate = 1;
    const skip = VideoSegment(
        VideoSegmentType.intro, Duration(seconds: 10), Duration(seconds: 38));
    var segment = skip as VideoSegment?;
    const palette = CinemaGlassPalette.light;
    await tester.pumpWidget(MaterialApp(
      theme: palette.theme,
      home: Scaffold(
        appBar: AppBar(),
        body: MobileVideoOptionsButton(
          readRate: () => chosenRate,
          setRate: (rate) async => chosenRate = rate,
          readChapters: () async => const [
            VideoChapter('开场', Duration.zero),
            VideoChapter('正片', Duration(minutes: 1)),
          ],
          readDiagnostics: () async => {'内核解码尺寸': '1280 × 720'},
          currentPosition: () => const Duration(seconds: 12),
          readSegment: () => segment,
          seekTo: (position) async => seeks.add(position),
        ),
      ),
    ));
    Future<void> open() async {
      await tester.tap(find.byTooltip('播放设置'));
      await tester.pumpAndSettle();
    }

    await open();
    final glass = find.byType(MobilePlayerGlass);
    final material =
        find.descendant(of: glass, matching: find.byType(Material)).first;
    expect(tester.widget<Material>(material).color,
        palette.surface.withValues(alpha: .84));
    await tester.tap(find.text('播放速度'));
    await tester.pumpAndSettle();
    final rate = find.text('1.5×');
    await tester.ensureVisible(rate);
    await tester.tap(rate);
    await tester.pumpAndSettle();
    expect(chosenRate, 1.5);

    await open();
    await tester.tap(find.text('影片章节'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('正片'));
    await tester.pumpAndSettle();
    expect(seeks, [const Duration(minutes: 1)]);

    await open();
    await tester.tap(find.text('跳过片头'));
    await tester.pumpAndSettle();
    expect(seeks, [const Duration(minutes: 1), const Duration(seconds: 38)]);

    segment = null;
    await open();
    expect(find.text('跳过片头'), findsNothing);
    await tester.tap(find.text('播放诊断'));
    await tester.pumpAndSettle();
    expect(find.text('1280 × 720'), findsOneWidget);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_status.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_backdrop.dart';

void main() {
  Future<void> render(
    WidgetTester tester, {
    bool loading = true,
    bool recovering = true,
    bool reconnecting = true,
    bool switchingEpisode = false,
    String? error,
  }) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobileVideoStatus(
              error: error,
              loading: loading,
              hasSource: true,
              recovering: recovering,
              reconnecting: reconnecting,
              switchingEpisode: switchingEpisode,
              connectionTakingLong: false,
            ),
          ),
        ),
      );

  testWidgets(
    'loading and both recovery states share one status without a spinner',
    (t) async {
      await render(t);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('连接恢复中…'), findsOneWidget);
      expect(find.text('正在加载视频…'), findsNothing);
    },
  );

  testWidgets(
    'an error replaces the loading status even during network recovery',
    (t) async {
      await render(t, error: '未收到视频画面');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('未收到视频画面'), findsOneWidget);
      expect(find.text('连接恢复中…'), findsNothing);
    },
  );

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets(
        'startup cover at $size stays below controls and is removed on ready',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      var backs = 0;
      Widget screen({required bool starting, bool reconnecting = false}) {
        return MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(fit: StackFit.expand, children: [
              if (starting) const MobileStartupBackdrop(),
              if (starting || reconnecting)
                MobileVideoStatus(
                  onStartupBackdrop: starting,
                  loading: starting,
                  hasSource: true,
                  recovering: false,
                  reconnecting: reconnecting,
                  connectionTakingLong: false,
                  error: null,
                ),
              Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  tooltip: '返回',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => backs++,
                ),
              ),
            ]),
          ),
        );
      }

      await t.pumpWidget(screen(starting: true));
      final cover = find.byType(MobileStartupBackdrop);
      expect(t.getSize(cover), size);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byType(Image), findsNothing);
      final backing =
          find.descendant(of: cover, matching: find.byType(ColoredBox));
      expect(t.widget<ColoredBox>(backing).color, Colors.black);
      expect(find.text('正在加载视频…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await t.tap(find.byTooltip('返回'));
      expect(backs, 1);
      await t.pumpWidget(screen(starting: false, reconnecting: true));
      expect(cover, findsNothing);
      expect(find.text('连接恢复中…'), findsOneWidget);
    });
  }

  testWidgets('ready playback removes status', (t) async {
    await render(t, loading: false, recovering: false, reconnecting: false);
    expect(find.byType(Text), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('episode handoff displays a single loading message', (t) async {
    await render(t,
        recovering: false, reconnecting: false, switchingEpisode: true);
    expect(find.text('正在切换剧集…'), findsOneWidget);
    expect(find.text('正在加载视频…'), findsNothing);
  });
}

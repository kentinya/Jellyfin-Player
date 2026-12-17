import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_player_panel.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_chrome.dart';
import 'package:media_kit/media_kit.dart';

class _Engine extends PlatformPlayer {
  _Engine() : super(configuration: const PlayerConfiguration()) {
    state = const PlayerState(
      playing: true,
      position: Duration(minutes: 2),
      duration: Duration(minutes: 40),
      videoParams: VideoParams(dw: 1920, dh: 1080),
    );
  }
  final seeks = <Duration>[];
  @override
  Future<void> seek(Duration duration) async => seeks.add(duration);
  void playing(bool value) => playingController.add(value);
}

const surface = ValueKey('video-chrome-surface');
const timeline = ValueKey('video-chrome-seek');
const title = ValueKey('video-chrome-title');
const preview = ValueKey('video-chrome-preview');
const panel = ValueKey('mobile-player-side-panel');

void viewport(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Widget chrome(Player player,
        {bool fullscreen = false, bool small = false, VoidCallback? enter,
          VoidCallback? back, VoidCallback? toggle}) =>
    MaterialApp(
      home: Scaffold(
        body: MobileVideoChrome(
          player: player,
          title: '海边车站',
          eyebrow: '潮汐来信 · 第 1 集',
          ready: true,
          fullscreen: fullscreen,
          pictureInPicture: small,
          enterPictureInPicture: enter,
          back: back ?? () {},
          toggleFullscreen: toggle ?? () {},
          tools: [
            for (final (label, icon) in const [
              ('选集', Icons.playlist_play),
              ('音轨', Icons.graphic_eq),
              ('字幕', Icons.closed_caption),
              ('播放设置', Icons.settings),
            ])
              IconButton(onPressed: () {}, icon: Icon(icon), tooltip: label),
          ],
          activeSegment: () => null,
        ),
      ),
    );

void main() {
  // The panel resolutions are the published values. Density is simulated,
  // not a claim about either device's current display-zoom setting.
  for (final (name, panel, density) in [
    ('Galaxy Z Flip4 inner screen', const Size(1080, 2640), 3.0),
    ('Xiaomi Pad 7 Ultra', const Size(2136, 3200), 2.5),
  ]) {
    for (final landscape in [false, true]) {
      testWidgets('$name ${landscape ? 'landscape' : 'portrait'} video controls',
          (t) async {
        t.view.devicePixelRatio = density;
        t.view.physicalSize =
            landscape ? Size(panel.height, panel.width) : panel;
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        final engine = _Engine();
        var returns = 0;
        var fullscreenToggles = 0;
        await t.pumpWidget(chrome(Player(platformPlayer: engine),
            fullscreen: landscape,
            back: () => returns++,
            toggle: () => fullscreenToggles++));
        final seek = t.getRect(find.byKey(timeline));
        final screen = t.view.physicalSize / density;
        expect(seek.left, greaterThanOrEqualTo(0));
        expect(seek.right, lessThanOrEqualTo(screen.width));
        expect(seek.bottom, lessThan(screen.height));
        for (final item in ['音轨', '字幕', '播放设置', '返回']) {
          expect(find.byTooltip(item).hitTestable(), findsOneWidget);
        }
        await t.tap(find.byTooltip('返回'));
        expect(returns, 1);
        expect(fullscreenToggles, 0);
        await t.tap(find.byTooltip(landscape ? '退出全屏' : '全屏'));
        expect(fullscreenToggles, 1);
        expect(returns, 1);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await engine.dispose();
      });
    }
  }

  testWidgets('PiP entry is explicit and small window hides player controls',
      (t) async {
    viewport(t, const Size(390, 844));
    final engine = _Engine();
    final player = Player(platformPlayer: engine);
    var requests = 0;
    await t.pumpWidget(chrome(player, enter: () => requests++));
    await t.tap(find.byTooltip('画中画'));
    expect(requests, 1);
    t.view.physicalSize = const Size(192, 108);
    await t.pumpWidget(chrome(player, small: true));
    expect(find.byTooltip('画中画'), findsNothing);
    expect(find.byKey(timeline), findsNothing);
    expect(find.byKey(title), findsNothing);
    expect(engine.seeks, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets(
      'phone controls follow 16:9 video and dragging shows time before one seek',
      (t) async {
    viewport(t, const Size(390, 844));
    final engine = _Engine();
    await t.pumpWidget(chrome(Player(platformPlayer: engine)));
    final top = t.getCenter(find.byKey(title)).dy;
    final rail = t.getCenter(find.byKey(timeline)).dy;
    final frameBottom = (844 + 390 * 9 / 16) / 2;
    expect(top, greaterThan(230));
    expect((rail - frameBottom).abs(), lessThan(44));
    expect(t.takeException(), isNull);

    final slider = t.getRect(find.byKey(timeline));
    final gesture = await t.startGesture(
      Offset(slider.left + slider.width * .15, slider.center.dy),
    );
    await t.pump();
    await gesture
        .moveTo(Offset(slider.left + slider.width * .63, slider.center.dy));
    await t.pump();
    expect(find.byKey(preview), findsOneWidget);
    expect(engine.seeks, isEmpty);
    await gesture.up();
    await t.pump();
    expect(engine.seeks, hasLength(1));
    expect(engine.seeks.single.inMinutes, inInclusiveRange(23, 28));
    expect(find.byKey(preview), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets('wide controls hide while playing and reveal on one tap',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    await t
        .pumpWidget(chrome(Player(platformPlayer: engine), fullscreen: true));
    expect(t.getCenter(find.byKey(timeline)).dy, greaterThan(300));
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 180));
    expect(find.byTooltip('播放设置').hitTestable(), findsNothing);
    await t.tapAt(const Offset(200, 125));
    await t.pumpAndSettle();
    expect(find.byTooltip('播放设置').hitTestable(), findsOneWidget);
    engine.playing(false);
    await t.pump();
    await t.pump(const Duration(seconds: 5));
    expect(find.byTooltip('播放设置').hitTestable(), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  for (final wide in [false, true]) {
    testWidgets('tools use a ${wide ? 'side' : 'bottom'} panel', (t) async {
      viewport(t, wide ? const Size(940, 420) : const Size(390, 844));
      String? picked;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      onPressed: () async {
                        picked = await showMobilePlayerPanel<String>(
                          context,
                          title: '选择工具',
                          icon: Icons.tune_rounded,
                          builder: (sheet) =>
                              ListView(shrinkWrap: true, children: [
                            ListTile(
                                title: const Text('简体中文'),
                                onTap: () => Navigator.pop(sheet, 'zh')),
                          ]),
                        );
                      },
                      child: const Text('音轨与字幕'),
                    ))),
      ));
      await t.tap(find.text('音轨与字幕'));
      await t.pumpAndSettle();
      expect(find.byKey(panel), wide ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('mobile-player-bottom-panel')),
          wide ? findsNothing : findsOneWidget);
      await t.tap(find.text('简体中文'));
      await t.pumpAndSettle();
      expect(picked, 'zh');
    });
  }
}

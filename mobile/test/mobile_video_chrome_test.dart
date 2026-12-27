import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_caption_style.dart';
import 'package:jellyfin_cinema_mobile/mobile_player_panel.dart';
import 'package:jellyfin_cinema_mobile/mobile_trickplay.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_chrome.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_options.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_status.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:media_kit/media_kit.dart';

class _Engine extends PlatformPlayer {
  _Engine({String caption = '', double? aspect, double rate = 1})
      : super(configuration: const PlayerConfiguration()) {
    state = PlayerState(
      playing: true,
      position: const Duration(minutes: 2),
      duration: const Duration(minutes: 40),
      rate: rate,
      videoParams: VideoParams(dw: 1920, dh: 1080, aspect: aspect),
      subtitle: [caption, ''],
    );
  }
  final seeks = <Duration>[];
  final rates = <double>[];
  Future<void>? pendingBoost;
  @override
  Future<void> seek(Duration duration) async => seeks.add(duration);
  @override
  Future<void> setRate(double rate) async {
    rates.add(rate);
    if (rate == 2) await pendingBoost;
    state = state.copyWith(rate: rate);
  }

  void position(Duration value) {
    state = state.copyWith(position: value);
    positionController.add(value);
  }

  void playing(bool value, {bool buffering = false}) {
    state = state.copyWith(playing: value, buffering: buffering);
    playingController.add(value);
    bufferingController.add(buffering);
  }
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
        {ThemeData? theme,
        bool small = false,
        VoidCallback? enter,
        Widget? status,
        Widget? decoder,
        bool Function()? playRequested,
        bool ready = true,
        bool gestures = false,
        Future<void> Function(double)? setRate,
        Color? videoBackground,
        bool showFlutterCaptions = true,
        ValueNotifier<String>? secondary}) =>
    MaterialApp(
      theme: theme,
      themeAnimationDuration: Duration.zero,
      home: Scaffold(
        backgroundColor: videoBackground,
        body: MobileVideoChrome(
          player: player,
          title: '海边车站',
          eyebrow: '潮汐来信 · 第 1 集',
          ready: ready,
          playRequested: playRequested,
          gestureCurrent: gestures ? () => true : null,
          setRate: setRate,
          pictureInPicture: small,
          playbackStatus: status,
          showFlutterCaptions: showFlutterCaptions,
          secondaryText: secondary,
          decoderPicker: decoder,
          enterPictureInPicture: enter,
          back: () {},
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
  testWidgets('playback controls follow the theme without recoloring the video',
      (t) async {
    viewport(t, const Size(390, 844));
    final engine = _Engine();
    final player = Player(platformPlayer: engine);
    const backdrop = Color(0xFFE4C08A);
    for (final palette in [CinemaGlassPalette.light, CinemaGlassPalette.dark]) {
      await t.pumpWidget(
          chrome(player, theme: palette.theme, videoBackground: backdrop));
      await t.pump();
      final seek = find.byKey(timeline);
      expect(SliderTheme.of(t.element(seek)).activeTrackColor, palette.accent);
      final timelineBox = t.widget<DecoratedBox>(
          find.byKey(const ValueKey('video-chrome-timeline-glass')));
      final timelineFill = (timelineBox.decoration as BoxDecoration).color!;
      expect(timelineFill.a, inExclusiveRange(.6, .8));
      final play = find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == '暂停');
      expect(t.widget<IconButton>(play).color,
          palette.theme.colorScheme.onPrimary);
      final playSurface =
          find.ancestor(of: play, matching: find.byType(Material)).first;
      expect(
          t.widget<Material>(playSurface).color!.a, inExclusiveRange(.6, .9));
      expect(
          t.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, backdrop);
    }
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets('decoder control is by the title and hidden in PiP', (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    final player = Player(platformPlayer: engine);
    const control =
        SizedBox(width: 90, height: 36, key: ValueKey('test-header-decoder'));
    final finder = find.byKey(const ValueKey('test-header-decoder'));
    await t.pumpWidget(chrome(player, decoder: control));
    final name = t.getCenter(find.byKey(title));
    final decoder = t.getCenter(finder);
    expect(decoder.dx, greaterThan(name.dx));
    expect((decoder.dy - name.dy).abs(), lessThan(32));
    await t.pumpWidget(chrome(player, small: true, decoder: control));
    expect(finder, findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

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
    expect(find.byIcon(Icons.replay_10_rounded), findsOneWidget);
    expect(find.byIcon(Icons.forward_10_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);
    expect(t.getCenter(find.byTooltip('暂停')).dx, closeTo(195, 1));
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
    await t.pumpWidget(chrome(Player(platformPlayer: engine)));
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);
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

  testWidgets('transport buttons still seek 10 seconds in both directions',
      (t) async {
    viewport(t, const Size(390, 844));
    final engine = _Engine();
    await t.pumpWidget(chrome(Player(platformPlayer: engine)));
    await t.tap(find.byTooltip('后退 10 秒'));
    await t.tap(find.byTooltip('前进 10 秒'));
    expect(engine.seeks, [
      const Duration(minutes: 1, seconds: 50),
      const Duration(minutes: 2, seconds: 10),
    ]);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  for (final (size, left, right) in [
    (const Size(390, 844), const Offset(65, 422), const Offset(325, 422)),
    (const Size(844, 390), const Offset(145, 195), const Offset(695, 195)),
  ]) {
    testWidgets(
        'double taps skip 10 seconds and do not reveal controls at $size',
        (t) async {
      viewport(t, size);
      final engine = _Engine();
      await t
          .pumpWidget(chrome(Player(platformPlayer: engine), gestures: true));
      await t.pump(const Duration(seconds: 4));
      await t.pump(const Duration(milliseconds: 200));
      final settings = find.byTooltip('播放设置').hitTestable();
      for (final point in [left, right]) {
        await t.tapAt(point);
        await t.pump(const Duration(milliseconds: 100));
        await t.tapAt(point);
        await t.pump(const Duration(milliseconds: 350));
        expect(settings, findsNothing);
      }
      expect(engine.seeks, [
        const Duration(minutes: 1, seconds: 50),
        const Duration(minutes: 2, seconds: 10),
      ]);
      await t.tapAt(right);
      await t.pump(const Duration(milliseconds: 320));
      await t.pump(const Duration(milliseconds: 180));
      expect(settings, findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await engine.dispose();
    });
  }

  testWidgets('keyboard arrows skip even with the timeline focused and clamp',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    await t.pumpWidget(chrome(Player(platformPlayer: engine), gestures: true));
    final sliderContext = t.element(find.byKey(timeline));
    final sliderFocus = find.descendant(
      of: find.byKey(timeline),
      matching: find.byType(FocusableActionDetector),
    );
    final node = t.widget<FocusableActionDetector>(sliderFocus).focusNode!;
    node.requestFocus();
    await t.pump();
    expect(node.hasPrimaryFocus, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(engine.seeks, [const Duration(minutes: 2, seconds: 10)]);
    engine.position(const Duration(seconds: 3));
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 200));
    final settings = find.byTooltip('播放设置').hitTestable();
    expect(settings, findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(engine.seeks.last, Duration.zero);
    expect(settings, findsNothing);
    engine.position(const Duration(minutes: 39, seconds: 57));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(engine.seeks.last, const Duration(minutes: 40));
    expect(settings, findsNothing);

    unawaited(showDialog<void>(
      context: sliderContext,
      builder: (_) => const AlertDialog(title: Text('菜单')),
    ));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(engine.seeks, hasLength(3));
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets(
      'keyboard arrows are disabled before ready and in picture-in-picture',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    final player = Player(platformPlayer: engine);
    await t.pumpWidget(chrome(player, gestures: true, ready: false));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpWidget(chrome(player, gestures: true, small: true));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(engine.seeks, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets('holding plays at 2× until release or touch cancellation',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine(rate: 1.25);
    await t.pumpWidget(chrome(Player(platformPlayer: engine),
        gestures: true, setRate: engine.setRate));
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 200));
    final settings = find.byTooltip('播放设置').hitTestable();
    final speedBadge = find.text('2×');
    for (final cancel in [false, true]) {
      final finger = await t.startGesture(const Offset(420, 190));
      await t.pump(const Duration(milliseconds: 600));
      expect(engine.state.rate, 2);
      expect(speedBadge, findsOneWidget);
      expect(settings, findsNothing);
      if (cancel) {
        await finger.cancel();
      } else {
        await finger.up();
      }
      await t.pump();
      expect(engine.state.rate, 1.25);
      expect(speedBadge, findsNothing);
      expect(settings, findsNothing);
    }
    expect(engine.rates, [2, 1.25, 2, 1.25]);
    expect(engine.seeks, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets(
      'a pending 2× write is restored after the video overlay is removed',
      (t) async {
    viewport(t, const Size(844, 390));
    final boost = Completer<void>();
    final engine = _Engine(rate: 1.5)..pendingBoost = boost.future;
    final player = Player(platformPlayer: engine);
    await t.pumpWidget(chrome(player, gestures: true, setRate: engine.setRate));
    final finger = await t.startGesture(const Offset(150, 195));
    await t.pump(const Duration(milliseconds: 600));
    expect(engine.rates, [2]);
    await t.pumpWidget(const SizedBox.shrink());
    boost.complete();
    await t.pump();
    expect(engine.rates, [2, 1.5]);
    expect(engine.state.rate, 1.5);
    await finger.cancel();
    await engine.dispose();
  });

  testWidgets(
      'going inactive releases the held rate without waiting for touch up',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine(rate: .75);
    await t.pumpWidget(chrome(Player(platformPlayer: engine),
        gestures: true, setRate: engine.setRate));
    final finger = await t.startGesture(const Offset(180, 175));
    await t.pump(const Duration(milliseconds: 600));
    expect(engine.state.rate, 2);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(engine.state.rate, .75);
    expect(find.text('2×'), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await finger.up();
    expect(engine.rates, [2, .75]);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets('swiping either way keeps the hidden controls hidden', (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    var playRequested = true;
    await t.pumpWidget(chrome(Player(platformPlayer: engine),
        gestures: true, playRequested: () => playRequested));
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 200));
    final settings = find.byTooltip('播放设置').hitTestable();
    final indicator = find.byKey(const ValueKey('video-gesture-indicator'));
    for (final delta in [const Offset(160, 0), const Offset(-160, 0)]) {
      expect(settings, findsNothing);
      final drag = await t.startGesture(const Offset(422, 195));
      await drag.moveBy(delta);
      await t.pump();
      expect(indicator, findsOneWidget);
      expect(settings, findsNothing);
      await drag.up();
      // Some engines briefly report neither playing nor buffering after seek.
      engine.playing(false);
      await t.pumpAndSettle();
      expect(settings, findsNothing);
      engine.playing(false, buffering: true);
      await t.pumpAndSettle();
      expect(settings, findsNothing);
      engine.playing(true);
      await t.pump(const Duration(milliseconds: 700));
      expect(indicator, findsNothing);
      expect(settings, findsNothing);
    }
    expect(engine.seeks, hasLength(2));
    expect(engine.seeks.first, greaterThan(const Duration(minutes: 2)));
    expect(engine.seeks.last, lessThan(const Duration(minutes: 2)));
    playRequested = false;
    engine.playing(false);
    await t.pumpAndSettle();
    expect(settings, findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets('repeated playback and buffering events do not flash controls',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    var playRequested = true;
    await t.pumpWidget(chrome(Player(platformPlayer: engine),
        playRequested: () => playRequested));
    final settings = find.byTooltip('播放设置').hitTestable();
    expect(settings, findsOneWidget);
    for (var tick = 0; tick < 4; tick++) {
      await t.pump(const Duration(seconds: 1));
      engine.playing(true);
      await t.pump();
    }
    await t.pump(const Duration(milliseconds: 180));
    expect(settings, findsNothing);
    engine.playing(false, buffering: true);
    await t.pumpAndSettle();
    expect(settings, findsNothing);
    engine.playing(true);
    await t.pumpAndSettle();
    expect(settings, findsNothing);

    playRequested = false;
    engine.playing(false, buffering: true);
    await t.pumpAndSettle();
    expect(settings, findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets('native subtitle takeover hides both Flutter cues reversibly',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine(caption: 'Primary caption');
    final player = Player(platformPlayer: engine);
    final secondary = ValueNotifier('Secondary caption');
    addTearDown(secondary.dispose);
    for (final showFlutter in [true, false, true]) {
      await t.pumpWidget(chrome(player,
          secondary: secondary, showFlutterCaptions: showFlutter));
      for (final key in ['mobile-primary-cue', 'mobile-secondary-cue']) {
        expect(find.byKey(ValueKey(key)),
            showFlutter ? findsOneWidget : findsNothing);
      }
    }
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  for (final size in [const Size(844, 390), const Size(1280, 800)]) {
    testWidgets(
        'captions stay white with thin edges and clear the seek panel at $size',
        (t) async {
      viewport(t, size);
      final engine = _Engine(caption: 'Primary caption');
      final secondary = ValueNotifier('Secondary caption');
      addTearDown(secondary.dispose);
      await t.pumpWidget(
          chrome(Player(platformPlayer: engine), secondary: secondary));

      final main = find.byKey(const ValueKey('mobile-primary-cue'));
      final sub = find.byKey(const ValueKey('mobile-secondary-cue'));
      final videoHeight = size.width / (16 / 9) < size.height
          ? size.width / (16 / 9)
          : size.height;
      for (final caption in [main, sub]) {
        final text = t.widget<Text>(caption);
        expect(text.style?.color, Colors.white);
        expect(text.style?.fontSize,
            MobileCaptionStyle.size(videoHeight, secondary: caption == sub));
        expect(text.style?.fontWeight, FontWeight.w600);
        final layers = t.widgetList<Text>(find.text(text.data!)).toList();
        expect(
            layers.map((layer) => layer.style?.color), contains(Colors.black));
        final edge = layers
            .map((layer) => layer.style?.foreground)
            .whereType<Paint>()
            .single;
        expect(edge.color, Colors.black);
        expect(edge.style, PaintingStyle.stroke);
        expect(edge.strokeWidth,
            closeTo(MobileCaptionStyle.stroke(text.style!.fontSize!), .0001));
      }

      final raised = t.getRect(main);
      expect(raised.bottom, lessThan(t.getTopLeft(find.byKey(timeline)).dy));
      await t.pump(const Duration(seconds: 4));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.getRect(main).bottom, greaterThan(raised.bottom));
      expect(t.widget<Text>(main).style?.color, Colors.white);
      await t.pumpWidget(const SizedBox.shrink());
      await engine.dispose();
    });
  }

  for (final size in [const Size(1280, 800), const Size(800, 1280)]) {
    testWidgets('letterboxed tablet dialogue stays inside the picture at $size',
        (t) async {
      viewport(t, size);
      final engine = _Engine(caption: 'Primary caption', aspect: 2.4);
      await t.pumpWidget(chrome(Player(platformPlayer: engine)));

      final pictureHeight = size.width / 2.4;
      final pictureBottom = (size.height + pictureHeight) / 2;
      final caption = find.byKey(const ValueKey('mobile-primary-cue'));
      expect(t.getRect(caption).bottom, lessThan(pictureBottom));
      await t.pump(const Duration(seconds: 4));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.getRect(caption).bottom,
          closeTo(pictureBottom - pictureHeight * .05, 1));
      await t.pumpWidget(const SizedBox.shrink());
      await engine.dispose();
    });
  }

  testWidgets('dialogue paints solid white letters without a backing',
      (t) async {
    viewport(t, const Size(844, 390));
    const dialogue = 'I          I';
    const backdrop = Color(0xFF9F2941);
    const capture = ValueKey('transparent-caption-probe');
    final engine = _Engine(caption: dialogue);
    final secondary = ValueNotifier(dialogue);
    addTearDown(secondary.dispose);
    await t.pumpWidget(RepaintBoundary(
      key: capture,
      child: chrome(Player(platformPlayer: engine),
          secondary: secondary, videoBackground: backdrop),
    ));
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 200));

    final origin = t.getTopLeft(find.byKey(capture));
    final samples = [
      for (final key in ['mobile-primary-cue', 'mobile-secondary-cue'])
        t.getRect(find.byKey(ValueKey(key))).shift(-origin),
    ];
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
    await t.runAsync(() async {
      final image = boundary.toImageSync();
      try {
        final rgba =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        for (final rect in samples) {
          final sample = rect.center;
          final offset =
              (sample.dy.floor() * image.width + sample.dx.floor()) * 4;
          expect(rgba.getUint32(offset), 0x9F2941FF);
          var solidWhitePixels = 0;
          for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
            for (var x = rect.left.ceil(); x < rect.right.floor(); x++) {
              if (rgba.getUint32((y * image.width + x) * 4) == 0xFFFFFFFF) {
                solidWhitePixels++;
              }
            }
          }
          expect(solidWhitePixels, greaterThan(10));
        }
      } finally {
        image.dispose();
      }
    });
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets(
      'visible controls do not shade the underlying video or native cues',
      (t) async {
    viewport(t, const Size(844, 390));
    final engine = _Engine();
    const backdrop = Color(0xFFE4C08A);
    const capture = ValueKey('caption-paint-probe');
    await t.pumpWidget(RepaintBoundary(
      key: capture,
      child: chrome(Player(platformPlayer: engine), videoBackground: backdrop),
    ));
    expect(find.byKey(timeline).hitTestable(), findsOneWidget);
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
    await t.runAsync(() async {
      final image = boundary.toImageSync();
      try {
        final rgba =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        // Sample the former bottom shade away from the control card.
        final offset = (350 * image.width + 10) * 4;
        expect(rgba.getUint32(offset), 0xE4C08AFF);
      } finally {
        image.dispose();
      }
    });
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  testWidgets(
      'tablet reconnect status replaces middle controls, not the seek bar',
      (t) async {
    viewport(t, const Size(1280, 800));
    final engine = _Engine();
    final player = Player(platformPlayer: engine);
    await t.pumpWidget(chrome(player,
        status: const MobileVideoStatus(
          error: null,
          loading: true,
          hasSource: true,
          recovering: false,
          reconnecting: true,
          connectionTakingLong: false,
        )));
    final message = find.text('连接恢复中…');
    expect(message, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byTooltip('暂停'), findsNothing);
    expect(find.byKey(timeline).hitTestable(), findsOneWidget);
    expect(find.byTooltip('返回').hitTestable(), findsOneWidget);
    expect(t.getRect(message).bottom,
        lessThan(t.getRect(find.byKey(timeline)).top));
    await t.pumpWidget(chrome(player));
    expect(message, findsNothing);
    expect(find.byTooltip('暂停'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
  });

  for (final screen in [
    const Size(1280, 800),
    const Size(800, 1280),
    const Size(390, 844),
    const Size(844, 390),
  ]) {
    testWidgets('gear and subpanels share the control anchor at $screen',
        (t) async {
      viewport(t, screen);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(children: [
            Positioned(
              right: screen.width > 600 ? 170 : 28,
              bottom: screen.width < 600 ? 270 : 20,
              child: MobileVideoOptionsButton(
                readRate: () => 1,
                setRate: (_) async {},
                readChapters: () async => [],
                readDiagnostics: () async => {'内核解码尺寸': '1280 × 720'},
                currentPosition: () => Duration.zero,
                readSegment: () => null,
                seekTo: (_) async {},
                showSeekPreview: (context, anchor) async {
                  await showMobileSeekPreview(
                    context,
                    anchor: anchor,
                    position: Duration.zero,
                    duration: const Duration(minutes: 2),
                    loadSource: () async => null,
                  );
                },
              ),
            ),
          ]),
        ),
      ));
      final gear = find.byTooltip('播放设置');
      final trigger = t.getRect(gear);
      final panelKey = screen.width < 600
          ? const ValueKey('mobile-player-bottom-panel')
          : panel;

      void expectAnchored(Finder finder) {
        final bounds = t.getRect(finder);
        expect(trigger.top - bounds.bottom, closeTo(38, 6));
        expect(bounds.right - trigger.right, closeTo(8, 6));
        expect(bounds.top, greaterThanOrEqualTo(10));
        expect(bounds.left, greaterThanOrEqualTo(12));
        expect(bounds.contains(trigger.center), isFalse);
      }

      for (final (feature, key) in [
        ('播放速度', panelKey),
        ('进度预览', panelKey),
        ('播放诊断', const ValueKey('mobile-diagnostics-panel')),
      ]) {
        await t.tap(gear);
        await t.pumpAndSettle();
        expectAnchored(find.byKey(panelKey));
        final entry = find.text(feature);
        await t.ensureVisible(entry);
        await t.tap(entry);
        await t.pumpAndSettle();
        expectAnchored(find.byKey(key));
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      expect(t.takeException(), isNull);
    });
  }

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

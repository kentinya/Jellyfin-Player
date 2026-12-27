import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/video_playback_chrome.dart';
import 'package:jellyfin_universal_player/video_playback_panels.dart';
import 'package:media_kit/media_kit.dart';

Widget _scene(Widget child, {ThemeData? theme}) =>
    MaterialApp(theme: theme, home: Scaffold(body: child));

Finder _button(String label) => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == label);

void main() {
  testWidgets('video controls use local translucent light and dark surfaces',
      (tester) async {
    final harness = _ControlsHarness();
    addTearDown(harness.close);
    for (final palette in [CinemaGlassPalette.light, CinemaGlassPalette.dark]) {
      await tester.pumpWidget(harness.bar(theme: palette.theme));
      await tester.pumpAndSettle();
      final glass = find.byKey(const ValueKey('desktop-video-timeline-glass'));
      final material =
          find.descendant(of: glass, matching: find.byType(Material)).first;
      expect(tester.widget<Material>(material).color,
          palette.surface.withValues(alpha: palette.isDark ? .73 : .77));
      expect(find.descendant(of: glass, matching: find.byType(BackdropFilter)),
          findsNothing);
      final play = tester.widget<IconButton>(_button('播放 (Space)'));
      expect(play.style?.backgroundColor?.resolve({}),
          palette.accent.withValues(alpha: .78));
      expect(play.style?.foregroundColor?.resolve({}),
          palette.theme.colorScheme.onPrimary);
      expect(
          SliderTheme.of(tester.element(find.byType(Slider).first))
              .activeTrackColor,
          palette.accent);
    }
  });

  testWidgets('playback side panels follow the selected light appearance',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'cinema_appearance_v1': 'light'});
    await tester.pumpWidget(const CinemaAppearanceScope(
      child: MaterialApp(
        home: Scaffold(
          body: DesktopPlaybackPanel(width: 490, child: Text('播放设置')),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final contents = find.text('播放设置');
    expect(Theme.of(tester.element(contents)).brightness, Brightness.light);
    expect(tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
        Colors.transparent);
    final glass = find.byKey(const ValueKey('desktop-video-panel-glass'));
    final material =
        find.descendant(of: glass, matching: find.byType(Material)).first;
    expect(tester.widget<Material>(material).color,
        CinemaGlassPalette.light.surface.withValues(alpha: .88));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('tool panel stays above its button and inside the player',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(860, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final glass = find.byKey(const ValueKey('desktop-video-panel-glass'));
    await tester.pumpWidget(_scene(const DesktopPlaybackPanel(
      anchor: Rect.fromLTWH(680, 490, 40, 40),
      child: SizedBox(height: 120),
    )));
    expect(tester.getRect(glass), const Rect.fromLTWH(364, 362, 356, 120));

    await tester.pumpWidget(_scene(const DesktopPlaybackPanel(
      anchor: Rect.fromLTWH(22, 18, 40, 40),
      child: SizedBox(height: 120),
    )));
    expect(tester.getRect(glass), const Rect.fromLTWH(14, 66, 356, 120));
    expect(tester.takeException(), isNull);
  });

  testWidgets('short player panels hug content and long lists still scroll',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(860, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final glass = find.byKey(const ValueKey('desktop-video-panel-glass'));
    await tester.pumpWidget(_scene(DesktopPlaybackPanel(
      width: 292,
      child: Builder(
          builder: (context) => buildPlaybackDecoderPanel(context, true)),
    )));
    await tester.pumpAndSettle();
    expect(tester.getSize(glass).width, 292);
    expect(tester.getSize(glass).height, lessThan(230));
    expect(find.text('软件解码').hitTestable(), findsOneWidget);

    await tester.pumpWidget(_scene(DesktopPlaybackPanel(
      child: Builder(
          builder: (context) => buildPlaybackOutputPanel(
                context,
                devices:
                    List.generate(20, (i) => AudioDevice('device-$i', '设备 $i')),
                selected: 'auto',
              )),
    )));
    await tester.pumpAndSettle();
    expect(tester.getSize(glass).width, 356);
    expect(tester.getSize(glass).height, lessThanOrEqualTo(560 * .72));
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    expect(find.text('设备 19').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'speed and output have separate toolbar buttons at small and wide sizes',
      (tester) async {
    final harness = _ControlsHarness();
    addTearDown(harness.close);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [500.0, 760.0, 860.0]) {
      await tester.binding.setSurfaceSize(Size(width, 560));
      await tester.pumpWidget(harness.bar(showExtras: true));
      await tester.pumpAndSettle();
      await tester.tap(_button('播放速度'));
      await tester.tap(_button('播放输出'));
      await tester.tap(_button('播放设置'));
      expect(tester.takeException(), isNull);
    }
    expect(
        harness.actions,
        List.generate(3, (_) => ['speed', 'output', 'settings'])
            .expand((x) => x)
            .toList());
  });

  testWidgets('title, play method and info reflect supplied state',
      (tester) async {
    final actions = <String>[];
    Widget header(bool ready, bool transcoding) => _scene(VideoPlaybackHeader(
          title: '第 2 集',
          subtitle: '第 1 季',
          playMethod: !ready ? null : (transcoding ? '服务器转码' : '直接播放'),
          usingTranscode: transcoding,
          canControl: ready,
          onBack: () => actions.add('back'),
          onInfo: () => actions.add('info'),
        ));

    await tester.pumpWidget(header(false, false));
    expect(find.text('第 2 集'), findsOneWidget);
    expect(find.text('第 1 季'), findsOneWidget);
    expect(find.text('直接播放'), findsNothing);
    expect(
      tester.widget<IconButton>(_button('播放信息 (I)')).onPressed,
      isNull,
    );
    await tester.pumpWidget(header(true, false));
    expect(find.text('直接播放'), findsOneWidget);
    expect(find.byIcon(Icons.high_quality_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('播放信息 (I)'));
    await tester.pumpWidget(header(true, true));
    expect(find.text('服务器转码'), findsOneWidget);
    expect(find.byIcon(Icons.swap_horiz_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    expect(actions, ['info', 'back']);
  });

  testWidgets('episode controls and status use current stream values',
      (tester) async {
    final harness = _ControlsHarness();
    addTearDown(harness.close);
    await tester.pumpWidget(harness.bar());
    expect(find.byIcon(Icons.replay_10_rounded), findsOneWidget);
    expect(find.byIcon(Icons.forward_10_rounded), findsOneWidget);
    expect(find.byTooltip('下一集'), findsOneWidget);
    await tester.tap(find.byTooltip('选集 (E)'));
    await tester.tap(find.byTooltip('播放 (Space)'));
    await tester.tap(find.byTooltip('下一集'));
    expect(harness.actions, ['episode', 'play', 'next']);

    harness.playing.add(true);
    harness.volume.add(0);
    harness.position.add(const Duration(seconds: 28));
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('暂停 (Space)'), findsOneWidget);
    expect(find.byTooltip('取消静音 (M)'), findsOneWidget);
    expect(find.text('38'), findsOneWidget); // 28s + 10s transcode offset
    await tester.tap(find.byTooltip('取消静音 (M)'));
    await tester.tap(find.byTooltip('全屏 (F / F11)'));
    await tester.pumpWidget(harness.bar(isEpisode: false, fullscreen: true));
    expect(find.byTooltip('选集 (E)'), findsNothing);
    expect(find.byTooltip('下一集'), findsNothing);
    await tester.tap(find.byTooltip('退出全屏 (Esc)'));
    expect(harness.actions,
        ['episode', 'play', 'next', 'mute', 'fullscreen', 'fullscreen']);

    await tester.pumpWidget(harness.bar(canControl: false));
    expect(tester.widget<IconButton>(_button('选集 (E)')).onPressed, isNull);
    expect(tester.widget<IconButton>(_button('暂停 (Space)')).onPressed, isNull);
  });

  testWidgets(
      'video deck keeps controls reachable at desktop and narrow widths',
      (tester) async {
    final harness = _ControlsHarness();
    addTearDown(harness.close);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.physicalSize = const Size(860, 560);
    await tester.pumpWidget(harness.bar());
    expect(tester.getCenter(_button('播放 (Space)')).dx, closeTo(430, 2));
    expect(tester.getCenter(_button('静音 (M)')).dx, lessThan(430));
    expect(tester.getCenter(_button('字幕')).dx, greaterThan(430));
    tester.view.physicalSize = const Size(560, 520);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('字幕'));
    await tester.tap(find.byTooltip('音轨'));
    await tester.tap(find.byTooltip('播放设置'));
    expect(harness.actions, ['subtitles', 'audio', 'settings']);
    expect(find.byType(Slider), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging the extracted timeline holds controls and seeks once',
      (tester) async {
    final harness = _ControlsHarness();
    addTearDown(harness.close);
    await tester.pumpWidget(harness.bar());
    final rect = tester.getRect(find.byType(Slider).first);
    final gesture = await tester
        .startGesture(Offset(rect.left + rect.width * .18, rect.center.dy));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    expect(harness.actions, ['seek:true']);
    expect(harness.seeks, isEmpty);
    await gesture.up();
    await tester.pump();
    expect(harness.actions, ['seek:true', 'seek:false']);
    expect(harness.seeks, hasLength(1));
    expect(harness.seeks.single, greaterThan(const Duration(seconds: 20)));
  });

  testWidgets('visible transport buttons still trigger relative seeks',
      (tester) async {
    final harness = _ControlsHarness();
    addTearDown(harness.close);
    await tester.pumpWidget(harness.bar());
    await tester.tap(_button('快退 10 秒 (←)'));
    await tester.tap(_button('快进 10 秒 (→)'));
    expect(harness.actions, ['rewind', 'forward']);
  });
}

class _ControlsHarness {
  final actions = <String>[];
  final seeks = <Duration>[];
  final playing = StreamController<bool>.broadcast();
  final volume = StreamController<double>.broadcast();
  final position = StreamController<Duration>.broadcast();

  void close() {
    unawaited(playing.close());
    unawaited(volume.close());
    unawaited(position.close());
  }

  Widget bar({
    bool isEpisode = true,
    bool canControl = true,
    bool fullscreen = false,
    bool showExtras = false,
    ThemeData? theme,
  }) =>
      _scene(
          VideoPlaybackControlBar(
            ready: true,
            error: null,
            syncError: null,
            canControl: canControl,
            isAudio: false,
            isEpisode: isEpisode,
            fullscreen: fullscreen,
            timelineKey: const ValueKey('episode-a'),
            timelineOffset: const Duration(seconds: 10),
            position: (
              stream: position.stream,
              initial: const Duration(seconds: 20)
            ),
            duration: (
              stream: const Stream.empty(),
              initial: const Duration(seconds: 120)
            ),
            playing: (stream: playing.stream, initial: false),
            volumeStream: volume.stream,
            readVolume: () => 65,
            format: (value) => '${value.inSeconds}',
            onSeek: seeks.add,
            onScrubbing: (held) => actions.add('seek:$held'),
            onVolume: (value) => actions.add('volume:$value'),
            onAdjustingVolume: (held) => actions.add('volume-hold:$held'),
            onRetry: () => actions.add('retry'),
            onRewind: () => actions.add('rewind'),
            onForward: () => actions.add('forward'),
            onTogglePlaying: () => actions.add('play'),
            onMute: () => actions.add('mute'),
            onNext: () => actions.add('next'),
            onChooseEpisode: () => actions.add('episode'),
            onChooseAudioTrack: () => actions.add('audio'),
            onChooseSubtitleTrack: () => actions.add('subtitles'),
            onSettings: () => actions.add('settings'),
            onSpeed: showExtras ? () => actions.add('speed') : null,
            onOutput: showExtras ? () => actions.add('output') : null,
            onFullscreen: () => actions.add('fullscreen'),
          ),
          theme: theme);
}

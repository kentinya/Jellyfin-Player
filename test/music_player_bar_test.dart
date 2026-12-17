import 'dart:ui' show PointerDeviceKind;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/music_player_bar.dart';
import 'package:jellyfin_universal_player/music_lyrics.dart';
import 'package:jellyfin_universal_player/queue_controller.dart';

class _Music extends ChangeNotifier implements MusicControls {
  @override
  final queue = const [
    JellyfinItem(id: 'a', name: 'Track A', type: 'Audio'),
    JellyfinItem(id: 'b', name: 'Track B', type: 'Audio'),
  ];
  @override
  final MusicQueueController controller = MusicQueueController(length: 2);
  @override
  late JellyfinItem? current = queue.first;
  @override
  JellyfinApi? get currentApi => null;
  @override
  Future<List<MusicLyricLine>> fetchLyrics(JellyfinItem track) async => [
        const MusicLyricLine(text: 'Line one', start: Duration.zero),
        const MusicLyricLine(text: 'Line two', start: Duration(seconds: 10)),
      ];
  @override
  bool playing = true;
  @override
  double volume = 100;
  @override
  Future<void> setVolume(double value) async {
    volume = value;
    notifyListeners();
  }
  @override
  bool get loading => false;
  @override
  String? get error => null;
  @override
  Duration position = const Duration(seconds: 7);
  @override
  Duration get duration => const Duration(seconds: 90);
  @override
  Future<void> playPause() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration target) async {
    position = target;
    notifyListeners();
  }

  @override
  Future<void> previous() => select(0);
  @override
  Future<void> next() => select(1);
  @override
  Future<void> select(int index) async {
    controller.select(index);
    current = queue[index];
    position = Duration.zero;
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    current = null;
    notifyListeners();
  }

  @override
  void toggleShuffle() {}
  @override
  void cycleRepeat() {}
}

void main() {
  testWidgets('cover opens the music stage and queue selection keeps it open',
      (tester) async {
    final audio = _Music();
    addTearDown(audio.dispose);
    final key = GlobalKey<NavigatorState>();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(860, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: key,
      home: const Scaffold(body: Text('Library')),
      builder: (context, child) => DesktopOverlay(
        child: Material(
            child: Column(children: [
          Expanded(child: child!),
          MusicPlayerBar(audio: audio, navigatorKey: key),
        ])),
      ),
    ));
    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('Line one'), findsOneWidget);
    final tabs = find.byKey(const ValueKey('music-now-playing-tabs'));
    await tester.tap(find.descendant(of: tabs, matching: find.text('队列')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Track B'));
    await tester.pumpAndSettle();
    expect(audio.current?.id, 'b');
    expect(find.text('播放队列 · 2 首'), findsOneWidget);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(audio.playing, isFalse);
    await tester.tap(find.descendant(of: tabs, matching: find.text('歌词')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Line two'));
    await tester.pumpAndSettle();
    expect(audio.position, const Duration(seconds: 10));
    await tester.tap(find.byTooltip('收起正在播放'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(audio.current?.id, 'b');
    expect(tester.takeException(), isNull);
  });

  testWidgets('music player menu controls volume', (tester) async {
    final audio = _Music();
    addTearDown(audio.dispose);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        home: const Scaffold(body: Text('Library')),
        builder: (context, child) => DesktopOverlay(
          child: Material(
            child: Column(
              children: [
                Expanded(child: child!),
                MusicPlayerBar(audio: audio, navigatorKey: key),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('音乐音量'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    final slider = find.byKey(const ValueKey('music-volume'));
    await tester.tapAt(tester.getCenter(slider));
    await tester.pumpAndSettle();
    expect(audio.volume, closeTo(50, 1));
    expect(find.text('50%'), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(slider) + const Offset(14, 24));
    await tester.pumpAndSettle();
    expect(audio.volume, 0);
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'desktop bar can hover, pause, switch and pick from queue above navigator',
      (tester) async {
    final audio = _Music();
    addTearDown(audio.dispose);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: key,
      home: const Scaffold(body: Text('Library')),
      builder: (context, child) => DesktopOverlay(
        child: Material(
            child: Column(children: [
          Expanded(child: child!),
          MusicPlayerBar(audio: audio, navigatorKey: key),
        ])),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Track A'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 10));
    await mouse.moveTo(tester.getCenter(find.byTooltip('暂停')));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await mouse.removePointer();

    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('播放'), findsOneWidget);
    await tester.tap(find.byTooltip('下一首'));
    await tester.pumpAndSettle();
    expect(find.text('Track A'), findsNothing);
    expect(find.text('Track B'), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget);
    await tester.tap(find.byTooltip('播放队列'));
    await tester.pumpAndSettle();
    expect(find.text('播放队列'), findsOneWidget);
    await tester.tap(find.text('Track A'));
    await tester.pumpAndSettle();
    expect(find.text('Track A'), findsOneWidget);
    expect(find.text('Track B'), findsNothing);
    await tester.tap(find.byTooltip('歌词'));
    await tester.pumpAndSettle();
    expect(find.text('Line one'), findsOneWidget);
    await tester.tap(find.text('Line two'));
    await tester.pumpAndSettle();
    expect(audio.position, const Duration(seconds: 10));
    await tester.tap(find.byTooltip('关闭正在播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('停止音乐'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止音乐'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_gestures.dart';

class _Levels implements VideoGestureLevels {
  final reads = <VideoGestureKind>[];
  final writes = <(VideoGestureKind, double)>[];
  Completer<double?>? pending;

  @override
  Future<double?> read(VideoGestureKind kind) async {
    reads.add(kind);
    return pending == null ? .5 : await pending!.future;
  }

  @override
  Future<double?> write(VideoGestureKind kind, double fraction) async {
    writes.add((kind, fraction));
    return kind == VideoGestureKind.volume
        ? (fraction * 10).round() / 10
        : fraction;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('horizontal drag previews once and seeks only on release',
      (t) async {
    final levels = _Levels();
    final seeks = <Duration>[];
    await _render(t, levels, seeks);
    final finger = await t.startGesture(const Offset(140, 180));
    await finger.moveBy(const Offset(22, 1));
    await finger.moveBy(const Offset(62, 3));
    await t.pump();
    expect(find.textContaining('+21 秒'), findsOneWidget);
    expect(seeks, isEmpty);
    expect(levels.writes, isEmpty);
    await finger.up();
    await t.pump();
    expect(seeks, [const Duration(milliseconds: 81000)]);
    await t.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('video-gesture-indicator')), findsNothing);
  });

  testWidgets('vertical gestures use left brightness and right media volume',
      (t) async {
    final levels = _Levels();
    final seeks = <Duration>[];
    await _render(t, levels, seeks);
    await t.dragFrom(const Offset(130, 185), const Offset(4, -170));
    await t.pump();
    expect(find.text('亮度 100%'), findsOneWidget);
    expect(levels.writes.last, (VideoGestureKind.brightness, 1.0));
    await t.dragFrom(const Offset(350, 112), const Offset(-2, 94));
    await t.pump();
    expect(find.text('音量 0%'), findsOneWidget);
    expect(levels.writes.last, (VideoGestureKind.volume, 0.0));
    expect(seeks, isEmpty);
    await t.pump(kDoubleTapMinTime);
  });

  testWidgets('letterbox edge, cancellation and disabled gestures do not seek',
      (t) async {
    final levels = _Levels();
    final seeks = <Duration>[];
    await _render(t, levels, seeks);
    await t.dragFrom(const Offset(3, 170), const Offset(120, 0));
    await t.dragFrom(const Offset(120, 12), const Offset(0, 110));
    final finger = await t.startGesture(const Offset(170, 140));
    await finger.moveBy(const Offset(102, 0));
    await finger.cancel();
    await t.pump();
    await _render(t, levels, seeks, enabled: false);
    await t.dragFrom(const Offset(170, 140), const Offset(102, 0));
    expect(seeks, isEmpty);
    expect(levels.reads, isEmpty);
    await t.pump(kDoubleTapMinTime);
  });

  testWidgets('late level query cannot adjust after leaving the live video',
      (t) async {
    final levels = _Levels()..pending = Completer<double?>();
    await _render(t, levels, []);
    final finger = await t.startGesture(const Offset(130, 185));
    await finger.moveBy(const Offset(0, -70));
    await t.pump();
    expect(levels.reads, [VideoGestureKind.brightness]);
    await finger.up();
    await _render(t, levels, [], enabled: false);
    levels.pending!.complete(.5);
    await t.pump();
    expect(levels.writes, isEmpty);
    await t.pump(kDoubleTapMinTime);
  });

  test('window brightness can be restored even after playback has left',
      () async {
    const channel = MethodChannel('test/brightness_scope');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var active = true;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'restore' ? null : .7;
    });
    final levels = AndroidVideoGestureLevels(
      channel: channel,
      current: () => active,
    );
    expect(await levels.write(VideoGestureKind.brightness, .7), .7);
    active = false;
    expect(await levels.write(VideoGestureKind.brightness, 1), isNull);
    await levels.restore();
    expect(calls.map((c) => c.method), ['set', 'restore']);
    expect(calls.first.arguments['owner'], calls.last.arguments['owner']);
    messenger.setMockMethodCallHandler(channel, null);
  });
}

Future<void> _render(WidgetTester t, _Levels levels, List<Duration> seeks,
    {bool enabled = true}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(480, 340);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: MobileVideoGestureSurface(
        frame: const Rect.fromLTWH(0, 66, 480, 208),
        enabled: enabled,
        onTap: () {},
        position: () => const Duration(minutes: 1),
        duration: () => const Duration(minutes: 40),
        seek: seeks.add,
        levels: levels,
      ),
    ),
  ));
}

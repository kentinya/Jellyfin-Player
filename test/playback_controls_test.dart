// Keep the Material import consistent with the existing Flutter application.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_controls.dart';

void main() {
  test('automatic hiding is blocked by pause, errors, loading and holds', () {
    bool allowed({bool playing = true, bool ready = true, bool error = false, bool held = false}) =>
      canHideControls(playing: playing, ready: ready, hasError: error, held: held);
    expect(allowed(), true);
    expect(allowed(playing: false), false);
    expect(allowed(ready: false), false);
    expect(allowed(error: true), false);
    expect(allowed(held: true), false);
  });

  test('skip targets clamp to current stream boundaries', () {
    const end = Duration(seconds: 120);
    expect(clampPlaybackPosition(const Duration(seconds: -10), end), Duration.zero);
    expect(clampPlaybackPosition(const Duration(seconds: 130), end), end);
    expect(clampPlaybackPosition(const Duration(seconds: 20), end), const Duration(seconds: 20));
  });

  testWidgets('single taps toggle controls, repeated double taps only toggle playback', (tester) async {
    bool visible = false;
    bool playing = true;
    var singles = 0;
    var doubles = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PlaybackSurfaceGestures(
      onSingleTap: () { singles++; visible = !visible; },
      onDoubleTap: () { doubles++; playing = !playing; },
      onScroll: (_) {}, onPointerDown: (_) {}))));
    final surface = find.byType(PlaybackSurfaceGestures);
    await tester.tap(surface);
    await tester.pump(const Duration(milliseconds: 350));
    expect(visible, true);
    await tester.tap(surface);
    await tester.pump(const Duration(milliseconds: 350));
    expect(visible, false);
    for (var i = 0; i < 2; i++) {
      await tester.tap(surface);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(surface);
      await tester.pump(const Duration(milliseconds: 350));
      expect(playing, i == 1);
    }
    expect(singles, 2);
    expect(doubles, 2);
    expect(visible, false);
  });

  testWidgets('timeline does not issue continuous seeks while dragging', (tester) async {
    final seeks = <Duration>[];
    final holds = <bool>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SizedBox(width: 500,
      child: PlaybackTimeline(position: const Duration(seconds: 20), duration: const Duration(seconds: 120),
        enabled: true, format: (d) => '${d.inSeconds}', onScrubbing: holds.add, onSeek: seeks.add))))));
    final slider = find.byType(Slider);
    final rect = tester.getRect(slider);
    final gesture = await tester.startGesture(Offset(rect.left + rect.width * .2, rect.center.dy));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    expect(seeks, isEmpty);
    expect(holds, [true]);
    await gesture.up();
    await tester.pump();
    expect(seeks.length, 1);
    expect(holds, [true, false]);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/close_coordinator.dart';
import 'package:jellyfin_universal_player/video_playback_host.dart';

void main() {
  test('route and shell share visibility without repeating notifications', () {
    final host = VideoPlaybackHost(stopMusic: () async {});
    addTearDown(host.dispose);
    final visible = host.nativeVideoVisible;
    final events = <bool>[];
    visible.addListener(() => events.add(visible.value));

    expect(visible.value, isFalse);
    host.setNativeVideoVisible(true);
    host.setNativeVideoVisible(true);
    host.setNativeVideoVisible(false);
    expect(events, [true, false]);
  });

  test('close captures video progress and sets shutdown before flushing',
      () async {
    final steps = <String>[];
    final host =
        VideoPlaybackHost(stopMusic: () async => steps.add('stop music'));
    addTearDown(host.dispose);
    await host.stopMusic();
    expect(host.isClosing, isFalse);
    host.setProgressFlusher(() async {
      expect(host.isClosing, isTrue);
      steps.add('save video');
    });

    final flush = host.beginClose();
    // A route may unregister while the shell waits for the window to hide.
    host.setProgressFlusher(null);
    expect(flush, isNotNull);
    await closeCinemaWindow(
      hide: () async => steps.add('hide'),
      destroy: () async => steps.add('destroy'),
      flush: [flush!],
    );
    expect(steps, ['stop music', 'hide', 'save video', 'destroy']);
    expect(host.beginClose(), isNull);
  });

  test('an old player clearing its completed save keeps the new save attached',
      () async {
    final host = VideoPlaybackHost(stopMusic: () async {});
    addTearDown(host.dispose);
    Future<void> previous() async => fail('previous player was already saved');
    var flushed = false;
    Future<void> next() async => flushed = true;
    host.setProgressFlusher(previous);
    host.setProgressFlusher(next);
    host.clearProgressFlusher(previous);
    await host.beginClose()!();
    expect(flushed, isTrue);
  });
}

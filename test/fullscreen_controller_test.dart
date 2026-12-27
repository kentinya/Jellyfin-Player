import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/fullscreen_controller.dart';

class FakeWindow implements FullscreenWindow {
  bool full = false;
  bool falseAcknowledgement = false;
  bool failEnter = false;
  bool failExit = false;
  Completer<void>? enterGate;
  final calls = <String>[];
  final animationFlags = <bool>[];
  final videoFlags = <bool>[];
  int previewReleases = 0;

  @override
  Future<bool> isFullScreen() async => full;

  @override
  Future<void> setFullScreen(bool target,
      {bool animate = false, bool nativeVideo = false}) async {
    calls.add('fullscreen:$target');
    animationFlags.add(animate);
    videoFlags.add(nativeVideo);
    if (target) {
      if (enterGate != null) await enterGate!.future;
      if (failEnter) throw StateError('entry failed');
      if (!falseAcknowledgement) full = true;
    } else {
      if (failExit) throw StateError('exit failed');
      full = false;
    }
  }

  @override
  Future<void> finishFullScreenTransition() async {
    previewReleases++;
  }

  @override
  Future<void> setForeground(bool focused) async {
    calls.add('focus:$focused');
  }
}

void main() {
  test('caption can paint hidden before resizing without confirming fullscreen',
      () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    final paint = Completer<void>();
    final entering =
        controller.set(true, animate: true, beforeResize: () async {
      expect(controller.chromeHidden.value, true);
      expect(controller.value, false);
      expect(window.calls, isEmpty);
      await paint.future;
    });
    await Future<void>.delayed(Duration.zero);
    expect(window.calls, isEmpty);
    paint.complete();
    await entering;
    expect(controller.value, true);
    await controller.set(false, animate: true);
    expect(controller.chromeHidden.value, false);
    controller.dispose();
  });

  test('both directions can animate while rollback is always immediate',
      () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await controller.set(true, animate: true);
    await controller.set(false, animate: true);
    window.failEnter = true;
    await expectLater(controller.set(true, animate: true), throwsStateError);
    expect(window.animationFlags, [true, true, true, false]);
    expect(window.previewReleases, 3);
    expect(controller.value, false);
    controller.dispose();
  });

  test('the fullscreen preview survives until windowed chrome has painted',
      () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await controller.set(true, animate: true, nativeVideo: true);
    final painted = Completer<void>();
    final exit = controller.set(false, animate: true, nativeVideo: true,
        afterResize: () async {
      expect(controller.value, false);
      expect(controller.chromeHidden.value, false);
      expect(window.previewReleases, 1);
      await painted.future;
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.transitioning, true);
    expect(window.previewReleases, 1);
    painted.complete();
    await exit;
    expect(window.videoFlags, [true, true]);
    expect(window.previewReleases, 2);
    expect(controller.transitioning, false);
    controller.dispose();
  });

  test('a failed post-resize paint cannot block preview release', () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await expectLater(
        controller.set(true, animate: true, afterResize: () async {
          throw StateError('paint failed');
        }),
        throwsStateError);
    expect(controller.value, true);
    expect(window.previewReleases, 1);
    expect(controller.transitioning, false);
    controller.dispose();
  });

  test('first click publishes fullscreen only after native geometry succeeds',
      () async {
    final gate = Completer<void>();
    final window = FakeWindow()..enterGate = gate;
    final controller = CinemaFullscreen(window: window);
    final entering = controller.toggle();
    expect(controller.transitioning, true);
    expect(controller.value, false);
    gate.complete();
    await entering;
    expect(controller.value, true);
    await controller.toggle();
    expect(controller.value, false);
    expect(window.calls, ['fullscreen:true', 'fullscreen:false']);
    controller.dispose();
  });

  test('a false native acknowledgement rolls back instead of showing exit icon',
      () async {
    final window = FakeWindow()..falseAcknowledgement = true;
    final controller = CinemaFullscreen(window: window);
    await expectLater(controller.toggle(), throwsStateError);
    expect(controller.value, false);
    expect(window.calls, ['fullscreen:true', 'fullscreen:false']);
    expect(controller.transitioning, false);
    controller.dispose();
  });

  test('native entry failure rolls back; the next click can retry', () async {
    final window = FakeWindow()..failEnter = true;
    final controller = CinemaFullscreen(window: window);
    await expectLater(controller.toggle(), throwsStateError);
    expect(controller.value, false);
    window.failEnter = false;
    await controller.toggle();
    expect(controller.value, true);
    controller.dispose();
  });

  test('exit queued during entry runs after entry', () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await Future.wait([controller.set(true), controller.set(false)]);
    expect(window.calls, ['fullscreen:true', 'fullscreen:false']);
    expect(controller.value, false);
    controller.dispose();
  });

  test(
      'focus changes serialize with fullscreen and do not affect normal windows',
      () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await controller.setForeground(true);
    await Future.wait([
      controller.set(true),
      controller.setForeground(false),
      controller.setForeground(true),
      controller.set(false),
      controller.setForeground(false)
    ]);
    expect(window.calls,
        ['fullscreen:true', 'focus:false', 'focus:true', 'fullscreen:false']);
    controller.dispose();
  });

  test('failed exit keeps fullscreen state until a successful retry', () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await controller.set(true);
    window.failExit = true;
    await expectLater(controller.set(false), throwsStateError);
    expect(controller.value, true);
    window.failExit = false;
    await controller.set(false);
    expect(controller.value, false);
    controller.dispose();
  });

  test('native geometry loss resets chrome only after restoring the window',
      () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await controller.set(true);
    window.full = false;
    await controller.syncNative();
    expect(window.calls.last, 'fullscreen:false');
    expect(controller.value, false);
    controller.dispose();
  });
}

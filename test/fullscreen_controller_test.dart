import 'dart:async';
import 'dart:ui' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/fullscreen_controller.dart';

class FakeWindow implements FullscreenWindow {
  bool full = false;
  bool falseAcknowledgement = false;
  bool failEnter = false;
  bool failExit = false;
  Completer<void>? enterGate, exitGate;
  final calls = <String>[];

  @override
  Future<bool> isFullScreen() async => full;

  @override
  Future<void> setFullScreen(bool target) async {
    calls.add('fullscreen:$target');
    if (target) {
      if (enterGate != null) await enterGate!.future;
      if (failEnter) throw StateError('entry failed');
      if (!falseAcknowledgement) full = true;
    } else {
      if (exitGate != null) await exitGate!.future;
      if (failExit) throw StateError('exit failed');
      full = false;
    }
  }

  @override
  Future<void> setForeground(bool focused) async {
    calls.add('focus:$focused');
  }
}

void main() {
  const windowed = Size(960, 600);
  const fullscreen = Size(1920, 1080);

  test('Windows changes chrome on the resized frame in either direction',
      () async {
    var viewport = windowed;
    final window = FakeWindow()
      ..enterGate = Completer<void>()
      ..exitGate = Completer<void>();
    final controller = CinemaFullscreen(
      window: window,
      readClientSize: () => viewport,
    );
    bool chromeVisible() => controller.windowChrome.value.visibleAt(viewport);

    final entering = controller.set(true);
    await Future<void>.delayed(Duration.zero);
    expect(window.calls, ['fullscreen:true']);
    expect(chromeVisible(), isTrue);
    viewport = fullscreen;
    expect(chromeVisible(), isFalse);
    expect(controller.value, isFalse);
    window.enterGate!.complete();
    await entering;
    expect(controller.value, isTrue);
    expect(chromeVisible(), isFalse);

    final leaving = controller.set(false);
    await Future<void>.delayed(Duration.zero);
    expect(chromeVisible(), isFalse);
    viewport = windowed;
    expect(chromeVisible(), isTrue);
    expect(controller.value, isTrue);
    window.exitGate!.complete();
    await leaving;
    expect(controller.value, isFalse);
    expect(chromeVisible(), isTrue);
    expect(controller.transitioning, isFalse);
    controller.dispose();
  });

  test('confirmed fullscreen controls chrome when the size is unchanged',
      () async {
    final window = FakeWindow()..enterGate = Completer<void>();
    final controller = CinemaFullscreen(
      window: window,
      readClientSize: () => windowed,
    );
    final entering = controller.set(true);
    await Future<void>.delayed(Duration.zero);
    expect(controller.windowChrome.value.visibleAt(windowed), isTrue);
    window.enterGate!.complete();
    await entering;
    expect(controller.windowChrome.value.visibleAt(windowed), isFalse);
    await controller.set(false);
    expect(controller.windowChrome.value.visibleAt(windowed), isTrue);
    controller.dispose();
  });

  test('failed entry resets the pending chrome change', () async {
    final window = FakeWindow()..failEnter = true;
    final controller = CinemaFullscreen(
      window: window,
      readClientSize: () => windowed,
    );
    await expectLater(controller.set(true), throwsStateError);
    expect(controller.value, isFalse);
    expect(controller.windowChrome.value.visibleAt(fullscreen), isTrue);
    expect(window.calls, ['fullscreen:true', 'fullscreen:false']);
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
    expect(controller.windowChrome.value.visibleAt(windowed), isFalse);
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

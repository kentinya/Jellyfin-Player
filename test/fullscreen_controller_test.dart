import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/fullscreen_controller.dart';

class FakeWindow implements FullscreenWindow {
  bool full = false;
  bool max = false;
  bool failEnter = false;
  Rect bounds = const Rect.fromLTWH(100, 120, 980, 640);
  final calls = <String>[];
  @override
  Future<bool> isFullScreen() async => full;
  @override
  Future<bool> isMaximized() async => max;
  @override
  Future<Rect> getBounds() async => bounds;
  @override
  Future<void> setBounds(Rect value) async { calls.add('bounds'); bounds = value; }
  @override
  Future<void> maximize() async { calls.add('maximize'); max = true; }
  @override
  Future<void> unmaximize() async { calls.add('unmaximize'); max = false; }
  @override
  Future<void> setFullScreen(bool value) async {
    calls.add('fullscreen:$value');
    if (failEnter && value) throw StateError('native failure');
    full = value;
  }
}

void main() {
  test('one fullscreen request from a normal window restores its prior bounds', () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    final original = window.bounds;
    await controller.toggle();
    expect(controller.value, true);
    expect(window.calls, ['maximize', 'fullscreen:true']);
    window.bounds = const Rect.fromLTWH(0, 0, 1920, 1080);
    await controller.toggle();
    expect(controller.value, false);
    expect(window.max, false);
    expect(window.bounds, original);
    expect(window.calls, ['maximize', 'fullscreen:true', 'fullscreen:false', 'unmaximize', 'bounds']);
    controller.dispose();
  });
  test('a previously maximized window remains maximized', () async {
    final window = FakeWindow()..max = true;
    final controller = CinemaFullscreen(window: window);
    await controller.set(true);
    await controller.set(false);
    expect(window.max, true);
    expect(window.calls, ['fullscreen:true', 'fullscreen:false']);
    controller.dispose();
  });
  test('failed native entry rolls back window and chrome state', () async {
    final window = FakeWindow()..failEnter = true;
    final controller = CinemaFullscreen(window: window);
    await expectLater(controller.set(true), throwsStateError);
    expect(controller.value, false);
    expect(window.max, false);
    controller.dispose();
  });
  test('an exit queued during entry runs after entry', () async {
    final window = FakeWindow();
    final controller = CinemaFullscreen(window: window);
    await Future.wait([controller.set(true), controller.set(false)]);
    expect(controller.value, false);
    expect(window.full, false);
    expect(window.max, false);
    controller.dispose();
  });
}

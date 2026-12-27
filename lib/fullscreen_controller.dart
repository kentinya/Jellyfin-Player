import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:cinema_window/cinema_window.dart';
import 'package:window_manager/window_manager.dart';

const double desktopWindowCaptionHeight = 40;

abstract class FullscreenWindow {
  Future<bool> isFullScreen();
  Future<void> setFullScreen(bool value, {bool animate = false});
  Future<void> setForeground(bool focused);
}

class NativeFullscreenWindow implements FullscreenWindow {
  const NativeFullscreenWindow();

  @override
  Future<bool> isFullScreen() => Platform.isWindows
      ? CinemaWindow.isFullScreen()
      : windowManager.isFullScreen();

  @override
  Future<void> setFullScreen(bool value, {bool animate = false}) =>
      Platform.isWindows
          ? CinemaWindow.setFullScreen(value, animate: animate)
          : windowManager.setFullScreen(value);

  @override
  Future<void> setForeground(bool focused) => Platform.isWindows
      ? CinemaWindow.setForeground(focused)
      : Future<void>.value();
}

/// Publish fullscreen to Flutter only after the native HWND actually covers
/// the monitor. All transitions and focus updates use the same queue.
class CinemaFullscreen extends ValueNotifier<bool> {
  CinemaFullscreen({FullscreenWindow? window})
      : _window = window ?? const NativeFullscreenWindow(),
        super(false);
  final FullscreenWindow _window;
  Future<void> _operation = Future<void>.value();
  int _pendingTransitions = 0;

  bool get transitioning => _pendingTransitions != 0;

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _operation.then((_) => action());
    _operation = next.catchError((Object _) {});
    return next;
  }

  Future<void> syncNative() => _enqueue(() async {
        final actual = await _window.isFullScreen();
        if (value && !actual) {
          // Restore the saved placement if native geometry was lost.
          await _window.setFullScreen(false);
        }
        value = actual;
      });

  Future<void> toggle() {
    if (transitioning) return _operation;
    return set(!value);
  }

  Future<void> setForeground(bool focused) => _enqueue(() async {
        if (value) await _window.setForeground(focused);
      });

  Future<void> set(bool target, {bool animate = false}) {
    _pendingTransitions++;
    return _enqueue(() async {
      try {
        await _window.setFullScreen(target, animate: animate);
        if (await _window.isFullScreen() != target) {
          throw StateError(target ? 'Windows 未进入全屏' : 'Windows 未退出全屏');
        }
        value = target;
      } catch (_) {
        if (target) {
          try {
            await _window.setFullScreen(false);
            value = await _window.isFullScreen();
          } catch (_) {/* Keep the last confirmed state. */}
        }
        rethrow;
      } finally {
        _pendingTransitions--;
      }
    });
  }
}

final cinemaFullscreen = CinemaFullscreen();

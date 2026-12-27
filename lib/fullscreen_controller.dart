import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:cinema_window/cinema_window.dart';
import 'package:window_manager/window_manager.dart';

abstract class FullscreenWindow {
  Future<bool> isFullScreen();
  Future<void> setFullScreen(bool value,
      {bool animate = false, bool nativeVideo = false});
  Future<void> finishFullScreenTransition();
  Future<void> setForeground(bool focused);
}

class NativeFullscreenWindow implements FullscreenWindow {
  const NativeFullscreenWindow();

  @override
  Future<bool> isFullScreen() => Platform.isWindows
      ? CinemaWindow.isFullScreen()
      : windowManager.isFullScreen();

  @override
  Future<void> setFullScreen(bool value,
          {bool animate = false, bool nativeVideo = false}) =>
      Platform.isWindows
          ? CinemaWindow.setFullScreen(value,
              animate: animate, nativeVideo: nativeVideo)
          : windowManager.setFullScreen(value);

  @override
  Future<void> finishFullScreenTransition() => Platform.isWindows
      ? CinemaWindow.finishFullScreenTransition()
      : Future<void>.value();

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
  final chromeHidden = ValueNotifier<bool>(false);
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
          // Do not leave native styles or a saved placement behind on failure.
          await _window.setFullScreen(false);
        }
        value = actual;
        chromeHidden.value = actual;
      });

  Future<void> toggle() {
    if (transitioning) return _operation;
    return set(!value);
  }

  Future<void> setForeground(bool focused) => _enqueue(() async {
        if (value) await _window.setForeground(focused);
      });

  Future<void> set(
    bool target, {
    bool animate = false,
    bool nativeVideo = false,
    Future<void> Function()? beforeResize,
    Future<void> Function()? afterResize,
  }) {
    _pendingTransitions++;
    return _enqueue(() async {
      try {
        if (target && animate && !value && beforeResize != null) {
          // Paint with the window caption out of the way before starting the
          // native resize, so the final frame doesn't jump by its height.
          chromeHidden.value = true;
          await beforeResize();
        }
        await _window.setFullScreen(target,
            animate: animate, nativeVideo: nativeVideo);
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
        chromeHidden.value = value;
        try {
          if (animate) {
            try {
              if (afterResize != null) await afterResize();
            } finally {
              await _window.finishFullScreenTransition();
            }
          }
        } finally {
          _pendingTransitions--;
        }
      }
    });
  }

  @override
  void dispose() {
    chromeHidden.dispose();
    super.dispose();
  }
}

final cinemaFullscreen = CinemaFullscreen();

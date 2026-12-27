import 'dart:io';

import 'package:cinema_window/cinema_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

const double desktopWindowCaptionHeight = 40;

/// Keeps the old chrome at the old viewport size, then selects the new chrome
/// in the first frame laid out with the resized viewport.
@immutable
class WindowChrome {
  const WindowChrome.settled(this._before)
      : _after = _before,
        _fromSize = null;

  const WindowChrome.resizing(this._before, this._after, this._fromSize);

  final bool _before, _after;
  final Size? _fromSize;

  bool visibleAt(Size viewport) =>
      _fromSize != null && viewport != _fromSize ? _after : _before;
}

abstract class FullscreenWindow {
  Future<bool> isFullScreen();
  Future<void> setFullScreen(bool value);
  Future<void> setForeground(bool focused);
}

class NativeFullscreenWindow implements FullscreenWindow {
  const NativeFullscreenWindow();

  @override
  Future<bool> isFullScreen() => Platform.isWindows
      ? CinemaWindow.isFullScreen()
      : windowManager.isFullScreen();

  @override
  Future<void> setFullScreen(bool value) => Platform.isWindows
      ? CinemaWindow.setFullScreen(value)
      : windowManager.setFullScreen(value);

  @override
  Future<void> setForeground(bool focused) => Platform.isWindows
      ? CinemaWindow.setForeground(focused)
      : Future<void>.value();
}

/// Publish fullscreen to Flutter only after the native HWND actually covers
/// the monitor. All transitions and focus updates use the same queue.
class CinemaFullscreen extends ValueNotifier<bool> {
  CinemaFullscreen({FullscreenWindow? window, Size? Function()? readClientSize})
      : _window = window ?? const NativeFullscreenWindow(),
        _readClientSize = readClientSize,
        super(false);
  final FullscreenWindow _window;
  final Size? Function()? _readClientSize;
  final _windowChrome = ValueNotifier(const WindowChrome.settled(true));
  ValueListenable<WindowChrome> get windowChrome => _windowChrome;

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
        _windowChrome.value = WindowChrome.settled(!value);
      });

  Future<void> toggle() {
    if (transitioning) return _operation;
    return set(!value);
  }

  Future<void> setForeground(bool focused) => _enqueue(() async {
        if (value) await _window.setForeground(focused);
      });

  Future<void> set(bool target) {
    _pendingTransitions++;
    return _enqueue(() async {
      try {
        final size = _readClientSize?.call();
        if (size != null && target != value) {
          _windowChrome.value = WindowChrome.resizing(!value, !target, size);
        }
        await _window.setFullScreen(target);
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
        _windowChrome.value = WindowChrome.settled(!value);
        _pendingTransitions--;
      }
    });
  }

  @override
  void dispose() {
    _windowChrome.dispose();
    super.dispose();
  }
}

final cinemaFullscreen = CinemaFullscreen(
  readClientSize: Platform.isWindows
      ? () {
          final view = WidgetsBinding.instance.platformDispatcher.implicitView;
          return view == null
              ? null
              : view.physicalSize / view.devicePixelRatio;
        }
      : null,
);

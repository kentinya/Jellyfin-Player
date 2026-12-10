import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

abstract class FullscreenWindow {
  Future<bool> isFullScreen();
  Future<bool> isMaximized();
  Future<Rect> getBounds();
  Future<void> setBounds(Rect bounds);
  Future<void> maximize();
  Future<void> unmaximize();
  Future<void> setFullScreen(bool value);
  Future<bool> isAlwaysOnTop();
  Future<void> setAlwaysOnTop(bool value);
}

class NativeFullscreenWindow implements FullscreenWindow {
  const NativeFullscreenWindow();
  @override
  Future<bool> isFullScreen() => windowManager.isFullScreen();
  @override
  Future<bool> isMaximized() => windowManager.isMaximized();
  @override
  Future<Rect> getBounds() => windowManager.getBounds();
  @override
  Future<void> setBounds(Rect bounds) => windowManager.setBounds(bounds);
  @override
  Future<void> maximize() => windowManager.maximize();
  @override
  Future<void> unmaximize() => windowManager.unmaximize();
  @override
  Future<void> setFullScreen(bool value) => windowManager.setFullScreen(value);
  @override
  Future<bool> isAlwaysOnTop() => windowManager.isAlwaysOnTop();
  @override
  Future<void> setAlwaysOnTop(bool value) => windowManager.setAlwaysOnTop(value);
}

/// One source of truth for the player and application chrome. The native
/// transition is serialized, and the prior normal/maximized state is restored.
class CinemaFullscreen extends ValueNotifier<bool> {
  CinemaFullscreen({FullscreenWindow? window}) : _window = window ?? const NativeFullscreenWindow(), super(false);
  final FullscreenWindow _window;
  Future<void> _operation = Future.value();
  bool transitioning = false;
  int _revision = 0;
  bool? _wasMaximized;
  bool? _wasAlwaysOnTop;
  Rect? _normalBounds;

  Future<void> syncNative() async {
    if (transitioning) return;
    final revision = _revision;
    final actual = await _window.isFullScreen();
    if (transitioning || revision != _revision) return;
    if (actual && !value) {
      _wasAlwaysOnTop ??= await _window.isAlwaysOnTop();
      if (transitioning || revision != _revision) return;
      await _window.setAlwaysOnTop(true);
    } else if (!actual && value) {
      if (_wasAlwaysOnTop != null) await _window.setAlwaysOnTop(_wasAlwaysOnTop!);
      _wasAlwaysOnTop = null;
    }
    if (!transitioning && revision == _revision) value = actual;
  }

  Future<void> toggle() {
    if (transitioning) return _operation;
    return set(!value);
  }

  /// Keep the taskbar behind the active fullscreen window, but release topmost
  /// when the user Alt+Tabs so other applications remain usable.
  Future<void> setForeground(bool focused) async {
    if (!value || transitioning) return;
    await _window.setAlwaysOnTop(focused || (_wasAlwaysOnTop ?? false));
  }

  Future<void> set(bool target) {
    final next = _operation.then((_) => _change(target));
    _operation = next.catchError((Object _) {});
    return next;
  }

  Future<void> _waitMaximized(bool target) async {
    for (var i = 0; i < 15; i++) {
      if (await _window.isMaximized() == target) return;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  Future<void> _restoreWindow() async {
    if (_wasMaximized == null) return;
    if (_wasMaximized!) {
      if (!await _window.isMaximized()) await _window.maximize();
    } else {
      if (await _window.isMaximized()) {
        await _window.unmaximize();
        await _waitMaximized(false);
      }
      if (_normalBounds != null) await _window.setBounds(_normalBounds!);
    }
    _wasMaximized = null;
    _normalBounds = null;
  }

  Future<void> _change(bool target) async {
    transitioning = true;
    _revision++;
    try {
      final actual = await _window.isFullScreen();
      if (target) {
        if (actual) {
          _wasAlwaysOnTop ??= await _window.isAlwaysOnTop();
          await _window.setAlwaysOnTop(true);
          value = true;
          return;
        }
        _wasMaximized = await _window.isMaximized();
        _wasAlwaysOnTop = await _window.isAlwaysOnTop();
        _normalBounds = _wasMaximized! ? null : await _window.getBounds();
        // Enter fullscreen from the original state. Pre-maximizing makes the
        // Windows backend treat a normal window as maximized before its frame transition.
        value = true;
        await _window.setFullScreen(true);
        await _window.setAlwaysOnTop(true);
        for (var i = 0; i < 15 && !await _window.isFullScreen(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (!await _window.isFullScreen()) {
          throw StateError('Windows 未进入全屏');
        }
      } else {
        if (actual) {
          await _window.setFullScreen(false);
          for (var i = 0; i < 15 && await _window.isFullScreen(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          if (await _window.isFullScreen()) throw StateError('Windows 未退出全屏');
        }
        await _restoreWindow();
        if (_wasAlwaysOnTop != null) await _window.setAlwaysOnTop(_wasAlwaysOnTop!);
        _wasAlwaysOnTop = null;
        value = false;
      }
    } catch (_) {
      if (target) {
        try {
          if (await _window.isFullScreen()) await _window.setFullScreen(false);
          await _restoreWindow();
          if (_wasAlwaysOnTop != null) await _window.setAlwaysOnTop(_wasAlwaysOnTop!);
          _wasAlwaysOnTop = null;
        } catch (_) { /* Best effort recovery. */ }
      }
      try { value = await _window.isFullScreen(); } catch (_) { value = false; }
      rethrow;
    } finally {
      transitioning = false;
    }
  }
}

final cinemaFullscreen = CinemaFullscreen();

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

/// One source of truth for the player and application chrome. The native
/// transition is serialized, and the prior normal/maximized state is restored.
class CinemaFullscreen extends ValueNotifier<bool> {
  CinemaFullscreen() : super(false);
  Future<void> _operation = Future.value();
  bool transitioning = false;
  bool? _wasMaximized;
  Rect? _normalBounds;

  Future<void> syncNative() async {
    if (transitioning) return;
    final actual = await windowManager.isFullScreen();
    if (!transitioning) value = actual;
  }

  Future<void> toggle() {
    if (transitioning) return _operation;
    return set(!value);
  }

  Future<void> set(bool target) {
    final next = _operation.then((_) => _change(target));
    _operation = next.catchError((Object _) {});
    return next;
  }

  Future<void> _waitMaximized(bool target) async {
    for (var i = 0; i < 15; i++) {
      if (await windowManager.isMaximized() == target) return;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  Future<void> _restoreWindow() async {
    if (_wasMaximized == null) return;
    if (_wasMaximized!) {
      if (!await windowManager.isMaximized()) await windowManager.maximize();
    } else {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
        await _waitMaximized(false);
      }
      if (_normalBounds != null) await windowManager.setBounds(_normalBounds!);
    }
    _wasMaximized = null;
    _normalBounds = null;
  }

  Future<void> _change(bool target) async {
    transitioning = true;
    try {
      final actual = await windowManager.isFullScreen();
      if (target) {
        if (actual) { value = true; return; }
        _wasMaximized = await windowManager.isMaximized();
        _normalBounds = _wasMaximized! ? null : await windowManager.getBounds();
        // Hide Flutter chrome immediately, then make the native transition.
        // Windows 0.5.x may require a maximized frame before entering fullscreen.
        value = true;
        if (!_wasMaximized!) {
          await windowManager.maximize();
          await _waitMaximized(true);
        }
        await windowManager.setFullScreen(true);
        if (!await windowManager.isFullScreen()) {
          throw StateError('Windows 未进入全屏');
        }
      } else {
        if (actual) await windowManager.setFullScreen(false);
        await _restoreWindow();
        value = false;
      }
    } catch (_) {
      if (target) {
        try {
          if (await windowManager.isFullScreen()) await windowManager.setFullScreen(false);
          await _restoreWindow();
        } catch (_) { /* Best effort recovery. */ }
      }
      try { value = await windowManager.isFullScreen(); } catch (_) { value = false; }
      rethrow;
    } finally {
      transitioning = false;
    }
  }
}

final cinemaFullscreen = CinemaFullscreen();

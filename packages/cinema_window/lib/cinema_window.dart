import 'package:flutter/services.dart';

/// Native Windows operations on the Flutter runner's top-level HWND.
class CinemaWindow {
  static const _channel = MethodChannel('jellyfin_cinema/native_window');

  static Future<bool> isFullScreen() async =>
      await _channel.invokeMethod<bool>('isFullScreen') ?? false;

  static Future<void> setFullScreen(bool value,
          {bool animate = false, bool nativeVideo = false}) =>
      _channel.invokeMethod<void>(
        animate ? 'animateFullScreen' : 'setFullScreen',
        animate ? {'target': value, 'nativeVideo': nativeVideo} : value,
      );

  static Future<void> finishFullScreenTransition() =>
      _channel.invokeMethod<void>('finishFullScreenTransition');

  static Future<void> setForeground(bool focused) async {
    await _channel.invokeMethod<void>('setForeground', focused);
  }

  static Future<void> hideToTray() => _channel.invokeMethod<void>('hideToTray');

  /// OS-wide CPU and busiest GPU engine percentages, when available.
  static Future<Map<String, Object?>?> readPlaybackMetrics() =>
      _channel.invokeMapMethod<String, Object?>('readPlaybackMetrics');

  /// A snapshot of the visible window's monitor, not a mode-change request.
  static Future<Map<String, Object?>?> readDisplayModes() =>
      _channel.invokeMapMethod<String, Object?>('readDisplayModes');

  static Future<String?> beginDisplayTrial({
    required int width,
    required int height,
    required int currentHz,
    required int targetHz,
  }) =>
      _channel.invokeMethod<String>('beginDisplayTrial', {
        'width': width,
        'height': height,
        'currentHz': currentHz,
        'targetHz': targetHz,
      });

  static Future<String?> displayTrialStatus() =>
      _channel.invokeMethod<String>('displayTrialStatus');

  static Future<String?> restoreDisplayTrial() =>
      _channel.invokeMethod<String>('restoreDisplayTrial');

  static void onTrayExit(Future<void> Function()? onExit) {
    _channel.setMethodCallHandler(onExit == null
        ? null
        : (call) async {
            if (call.method == 'trayExit') await onExit();
          });
  }
}

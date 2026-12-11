import 'package:flutter/services.dart';

/// Native Windows operations on the Flutter runner's top-level HWND.
class CinemaWindow {
  static const _channel = MethodChannel('jellyfin_cinema/native_window');

  static Future<bool> isFullScreen() async =>
      await _channel.invokeMethod<bool>('isFullScreen') ?? false;

  static Future<void> setFullScreen(bool value) async {
    await _channel.invokeMethod<void>('setFullScreen', value);
  }

  static Future<void> setForeground(bool focused) async {
    await _channel.invokeMethod<void>('setForeground', focused);
  }

  static Future<void> hideToTray() => _channel.invokeMethod<void>('hideToTray');

  static void onTrayExit(Future<void> Function()? onExit) {
    _channel.setMethodCallHandler(onExit == null
        ? null
        : (call) async {
            if (call.method == 'trayExit') await onExit();
          });
  }
}

import 'dart:async';

import 'package:flutter/services.dart';

/// Samples the current engine only while the playback page owns fullscreen.
class MobileRefreshRate {
  MobileRefreshRate(
    this.read, {
    this.period = const Duration(seconds: 2),
    this.channel = const MethodChannel('app.jellyfincinema/video_refresh_rate'),
  });

  final Future<double?> Function() read;
  final Duration period;
  final MethodChannel channel;
  Timer? _timer;
  bool _reading = false;
  double? _sent;

  static double? effectiveFps(double? nominal, double speed) {
    if (nominal == null || !nominal.isFinite || nominal < 1 || nominal > 1000) {
      return null;
    }
    final fps = nominal * speed;
    return fps.isFinite && fps >= 1 && fps <= 1000 ? fps : null;
  }

  void setActive(bool active) {
    if (active == (_timer != null)) return;
    if (active) {
      _timer = Timer.periodic(period, (_) => unawaited(_poll()));
      unawaited(_poll());
    } else {
      _timer?.cancel();
      _timer = null;
      _send(null);
    }
  }

  Future<void> _poll() async {
    final timer = _timer;
    if (timer == null || _reading) return;
    _reading = true;
    try {
      final fps = await read();
      if (identical(timer, _timer) && fps != null) _send(fps);
    } catch (_) {
      // Keep the last request during transient unknowns, e.g. a buffer stall.
      // Only a confirmed rate change or deactivation should alter the mode.
    } finally {
      _reading = false;
    }
  }

  void _send(double? fps) {
    final sent = _sent;
    if (fps == sent ||
        (fps != null && sent != null && (fps / sent - 1).abs() < 0.0002)) {
      return;
    }
    _sent = fps;
    unawaited(_request(fps));
  }

  Future<void> _request(double? fps) async {
    try {
      await channel.invokeMethod<void>('setRate', fps);
    } catch (_) {
      // Older Android builds or the system can decline the preference.
    }
  }
}

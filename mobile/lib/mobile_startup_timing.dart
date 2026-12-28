import 'dart:async';

abstract final class MobileStartupTiming {
  static const openLimit = Duration(seconds: 30);
  static const inputIdleLimit = Duration(seconds: 30);
  static const frameLimit = Duration(seconds: 12);
  static const surfaceLimit = Duration(seconds: 5);
  static const poll = Duration(milliseconds: 90);

  static Future<T?> waitForSurface<T>(Completer<T?> pending,
          {Duration limit = surfaceLimit}) =>
      pending.future.timeout(limit, onTimeout: () {
        // A late platform-view callback must not complete an expired attempt.
        if (!pending.isCompleted) pending.complete(null);
        return null;
      });

  static Future<bool> waitForMpvVideo({
    required Future<String> Function(String) read,
    required bool Function() current,
    bool Function()? decoded,
    int? Function()? receivedBytes,
    required Duration idleLimit,
    required Duration poll,
  }) async {
    final idle = Stopwatch()..start();
    var previousBytes = receivedBytes?.call() ?? 0;
    double? cachedUntil;
    while (current()) {
      if (decoded?.call() == true) return true;
      // The track codec can be known before the decoder is initialized.
      final state = await Future.wait([
        read('current-tracks/video/decoder'),
        read('video-out-params/pixelformat'),
        read('demuxer-cache-time'),
        read('cache-speed'),
      ]);
      if (!current()) return false;
      if (state[0].trim().isNotEmpty || state[1].trim().isNotEmpty) {
        return true;
      }
      final end = double.tryParse(state[2]);
      final speed = double.tryParse(state[3]);
      // The demuxer may be seeking and consuming network bytes before it can
      // publish cache properties or a video track.
      final bytes = receivedBytes?.call();
      if (bytes != null && bytes > previousBytes) {
        previousBytes = bytes;
        idle.reset();
      }
      if (end != null &&
          end.isFinite &&
          (cachedUntil == null || end > cachedUntil)) {
        cachedUntil = end;
        idle.reset();
      }
      if (bytes == null && speed != null && speed.isFinite && speed > 0) {
        idle.reset();
      }
      if (idle.elapsed >= idleLimit) break;
      await Future<void>.delayed(poll);
    }
    return false;
  }
}

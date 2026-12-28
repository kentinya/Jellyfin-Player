import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_timing.dart';

void main() {
  test('a surface timeout completes the old waiter before retry', () async {
    final expired = Completer<String?>();
    expect(await MobileStartupTiming.waitForSurface(expired, limit: Duration.zero),
        isNull);
    expect(expired.isCompleted, isTrue);
    expect(await expired.future, isNull);

    final retry = Completer<String?>();
    final ready = MobileStartupTiming.waitForSurface(retry);
    retry.complete('new surface');
    expect(await ready, 'new surface');
  });

  test('relay body bytes keep the input wait alive before video discovery',
      () async {
    var reads = 0;
    final ready = await MobileStartupTiming.waitForMpvVideo(
      read: (key) async {
        if (key != 'current-tracks/video/decoder') return '';
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return ++reads == 3 ? 'decoder' : '';
      },
      current: () => true,
      receivedBytes: () => reads * 1024,
      idleLimit: const Duration(milliseconds: 5),
      poll: Duration.zero,
    );
    expect(ready, isTrue);
    expect(reads, 3);
  });

  test('stalled relay expires even when mpv still reports positive cache speed',
      () async {
    var reads = 0;
    final ready = await MobileStartupTiming.waitForMpvVideo(
      read: (key) async {
        if (key == 'cache-speed') return '4096';
        if (key != 'current-tracks/video/decoder') return '';
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return ++reads == 3 ? 'decoder' : '';
      },
      current: () => true,
      receivedBytes: () => 1024,
      idleLimit: const Duration(milliseconds: 5),
      poll: Duration.zero,
    );
    expect(ready, isFalse);
    expect(reads, 1);
  });
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_refresh_rate.dart';

void main() {
  test('effective rate uses the fractional source rate and playback speed', () {
    final fps = 24000 / 1001;
    expect(MobileRefreshRate.effectiveFps(fps, 1), fps);
    expect(MobileRefreshRate.effectiveFps(fps, 2), fps * 2);
    expect(MobileRefreshRate.effectiveFps(null, 1), isNull);
    expect(MobileRefreshRate.effectiveFps(double.nan, 1), isNull);
    expect(MobileRefreshRate.effectiveFps(24, double.infinity), isNull);
  });

  const channel = MethodChannel('app.jellyfincinema/video_refresh_rate');

  testWidgets('updates only for changed rates and clears when inactive',
      (tester) async {
    final requests = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        expectSync(call.method, 'setRate');
        requests.add(call.arguments);
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    var fps = 24.0;
    var unreadable = false;
    var readFailed = false;
    final refresh = MobileRefreshRate(() async {
      if (readFailed) throw TimeoutException('fps temporarily unavailable');
      return unreadable ? null : fps;
    });
    refresh.setActive(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(requests, [24.0]);

    unreadable = true;
    await tester.pump(const Duration(seconds: 2));
    readFailed = true;
    await tester.pump(const Duration(seconds: 2));
    expect(requests, [24.0]);
    unreadable = readFailed = false;
    fps = 24000 / 1001;
    await tester.pump(const Duration(seconds: 2));
    expect(requests, [24.0, fps]);
    refresh.setActive(false);
    await tester.pump(const Duration(seconds: 3));
    expect(requests, [24.0, fps, null]);
    refresh.setActive(true);
    await tester.pump();
    expect(requests.last, fps);
    refresh.setActive(false);
  });

  testWidgets('does not apply a frame rate read that finishes after exit',
      (tester) async {
    final pending = Completer<double?>();
    final requests = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        requests.add(call.arguments);
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final refresh = MobileRefreshRate(() => pending.future);
    refresh.setActive(true);
    refresh.setActive(false);
    pending.complete(24);
    await tester.pump();
    expect(requests, isEmpty);
  });
}

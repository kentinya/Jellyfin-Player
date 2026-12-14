// Keep the Material API compatible with both Flutter SDK versions.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/windows_display_modes.dart';

void main() {
  const desktop = <String, Object?>{
    'width': 3840,
    'height': 2160,
    'currentHz': 120,
    'otherHz': [60, 24, 60, 120],
  };

  test('keeps only distinct, sorted alternative integer modes', () {
    final snapshot = WindowsDisplayModes.fromNative(desktop)!;
    expect(snapshot.currentHz, 120);
    expect(snapshot.otherHz, [24, 60]);
  });

  test('does not present a default sentinel or fractional placeholder', () {
    for (final fields in [
      {'width': 0},
      {'currentHz': 1},
      {
        'otherHz': [0, 60]
      },
      {
        'otherHz': [23.976]
      },
      {'otherHz': null},
    ]) {
      expect(WindowsDisplayModes.fromNative({...desktop, ...fields}), isNull);
    }
    expect(WindowsDisplayModes.fromNative(null), isNull);
  });

  test('missing or invalid timing does not turn a nominal mode into timing',
      () {
    for (final fields in [
      <String, Object?>{},
      {'rateNumerator': 24000},
      {'rateNumerator': 24000, 'rateDenominator': 0},
      {'rateNumerator': '24000', 'rateDenominator': 1001},
    ]) {
      final result = WindowsDisplayModes.fromNative({...desktop, ...fields})!;
      expect(result.currentHz, 120);
      expect(result.signalHz, isNull);
    }
  });

  testWidgets('reads only on demand; retry replaces or clears old results',
      (tester) async {
    const channel = MethodChannel('jellyfin_cinema/native_window');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'readDisplayModes');
      expect(call.arguments, isNull);
      switch (++reads) {
        case 1:
          return {...desktop, 'rateNumerator': 120000, 'rateDenominator': 1001};
        case 2:
          return {
            'width': 1920,
            'height': 1080,
            'currentHz': 60,
            'otherHz': <int>[],
          };
        default:
          throw PlatformException(code: 'display_unavailable');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: WindowsDisplayModesReadout(
                probe: PlaybackProbe({
      'container-fps': '23.976',
      'speed': '1',
      'display-fps': '120',
    })))));
    expect(reads, 0);
    await tester.tap(find.text('读取当前屏幕模式'));
    await tester.pumpAndSettle();
    expect(find.text('读取时：3840 × 2160 · 120 Hz'), findsOneWidget);
    expect(find.text('同分辨率的其他标称档位：24 Hz、60 Hz'), findsOneWidget);
    expect(find.text('Windows 输出模式时序：119.880 Hz'), findsOneWidget);
    expect(find.text('此模式与视频：5× 整数倍匹配'), findsOneWidget);

    await tester.tap(find.text('重新读取当前屏幕模式'));
    await tester.pumpAndSettle();
    expect(find.text('读取时：3840 × 2160 · 120 Hz'), findsNothing);
    expect(find.text('读取时：1920 × 1080 · 60 Hz'), findsOneWidget);
    expect(find.text('未枚举到同分辨率的其他刷新率'), findsOneWidget);
    expect(find.text('Windows 输出模式时序：未读取'), findsOneWidget);
    expect(find.text('此模式与视频：5× 整数倍匹配'), findsNothing);

    await tester.tap(find.text('重新读取当前屏幕模式'));
    await tester.pumpAndSettle();
    expect(find.text('读取时：1920 × 1080 · 60 Hz'), findsNothing);
    expect(find.text('暂未读取到当前屏幕模式，可重新读取。'), findsOneWidget);
    expect(reads, 3);
  });
}

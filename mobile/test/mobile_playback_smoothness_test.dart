import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_smoothness.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';

MobilePlaybackSmoothness _sample(Map<String, String> values, {double? hz}) =>
    MobilePlaybackSmoothness(
      PlaybackProbe(values),
      display: AndroidDisplayTiming(refreshHz: hz, modeHz: 120),
    );

void main() {
  test('Android reports fractional Hz separately from the nominal mode', () {
    final display = AndroidDisplayTiming.parse(
        {'refreshHz': 59.94, 'modeHz': 120.0, 'requestedHz': 47.952});
    expect(display.refreshHz, 59.94);
    expect(display.modeHz, 120);
    expect(display.rows['请求的刷新率（不代表已切换）'], '47.952 Hz');
    expect(
        AndroidDisplayTiming.parse({'refreshHz': double.nan, 'modeHz': '120'})
            .modeHz,
        isNull);
  });

  test('cadence is a theory, independent of caching and drop counters', () {
    final previous = _sample({
      'decoder-frame-drop-count': '7',
      'frame-drop-count': '1',
      'seeking': 'no',
    }, hz: 60);
    final rows = _sample({
      'decoder-frame-drop-count': '9',
      'frame-drop-count': '1',
      'seeking': 'no',
      'container-fps': '24',
      'speed': '1',
      'paused-for-cache': 'yes',
      'cache-buffering-state': '63',
      'demuxer-cache-duration': '0.2',
    }, hz: 60)
        .rows(previous);
    expect(rows['理论刷新节奏'], contains('3:2'));
    expect(rows['缓存等待'], '正在等待缓冲 · 63%');
    expect(rows['解码丢帧'], '9 帧累计 · 本次 +2 帧');
    expect(rows['渲染丢帧'], '1 帧累计 · 本次 +0 帧');
    expect(rows['当前显示模式标称刷新率'], '120.000 Hz');
  });

  test('unknown timing, seeking, and counter reset do not invent deltas', () {
    final past = _sample({'frame-drop-count': '10', 'seeking': 'no'});
    final rows = _sample({
      'display-fps': '60',
      'container-fps': '30',
      'speed': '1',
      'frame-drop-count': '3',
      'seeking': 'yes',
    }).rows(past);
    expect(rows['理论刷新节奏'], '未确认');
    expect(rows['缓存等待'], '未确认');
    expect(rows['渲染丢帧'], '3 帧累计 · 本次增量未确认');
    expect(rows['解码丢帧'], '未报告');
  });

  testWidgets('panel polls only while visible and verifies current audio step',
      (t) async {
    int calls = 0, delay = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MobileSmoothnessPanel(
        read: () async {
          calls++;
          return _sample({'audio-delay': (delay / 1000).toString()});
        },
        setDelay: (value) async {
          delay = value;
          return true;
        },
      )),
    ));
    await t.pumpAndSettle();
    expect(calls, 1);
    await t.pump(const Duration(seconds: 1));
    expect(calls, 2);
    final control = find.text('延后 25 ms');
    await t.ensureVisible(control);
    await t.tap(control);
    await t.pump();
    expect(delay, 25);
    expect(find.text('声音延后 25 ms'), findsWidgets);
    await t.pumpWidget(const SizedBox.shrink());
    final stopped = calls;
    await t.pump(const Duration(seconds: 3));
    expect(calls, stopped);
  });
}

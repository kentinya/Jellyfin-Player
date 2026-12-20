import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_diagnostics_panel.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_metrics.dart';

const start = MobilePlaybackCounters(
  elapsedMs: 1000,
  cpuMs: 100,
  cores: 4,
  receivedBytes: 1200,
);

void main() {
  test('uses the counter deltas, not the film bitrate or GPU clocks', () {
    const current = MobilePlaybackCounters(
      elapsedMs: 2000,
      cpuMs: 1100,
      cores: 4,
      receivedBytes: 1001200,
      gpuPercent: 37,
    );
    expect(current.rows(start), {
      'CPU（播放器进程）': '25.0%',
      'GPU（整机）': '37%',
      '接收网速（本应用）': '8.00 Mbps',
    });
  });

  test('counter resets, changed core count and missing GPU are not zero', () {
    const reset = MobilePlaybackCounters(
      elapsedMs: 2000,
      cpuMs: 80,
      cores: 6,
      receivedBytes: -1,
    );
    expect(reset.rows(start).values, ['未报告', '设备未开放', '未报告']);
    const idle = MobilePlaybackCounters(
      elapsedMs: 2000,
      cpuMs: 100,
      cores: 4,
      receivedBytes: 1200,
      gpuPercent: 0,
    );
    expect(idle.rows(start).values, ['0.0%', '0%', '0.00 Mbps']);
  });

  testWidgets('only samples while diagnostics are open', (tester) async {
    var count = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MobileDiagnosticsPanel(
          reading: Future.value(const {'协商的送流方式': '原画直放'}),
          readCounters: () async {
            final i = count++;
            return MobilePlaybackCounters(
              elapsedMs: 1000 + i * 1000,
              cpuMs: 100 + i * 1000,
              cores: 4,
              receivedBytes: 1200 + i * 1000000,
              gpuPercent: 37,
            );
          },
        ),
      ),
    ));
    await tester.pump();
    expect(count, 1);
    expect(find.text('采样中…'), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('25.0%'), findsOneWidget);
    expect(find.text('37%'), findsOneWidget);
    expect(find.text('8.00 Mbps'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(count, 2);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_diagnostics_panel.dart';

const _data = {
  '协商的送流方式': '原画直放',
  '内核解码尺寸': '3840 × 2160',
  '视频编码': 'HEVC',
  '当前送入的音轨编码': 'AAC',
  '播放器音频输出（mpv）': 'PCM',
  '实际输出设备': '未确认（未取得当前音频路由）',
  '安卓已连接输出': '本机扬声器、HDMI',
  'PCM 输出采样率': '48000 Hz',
  '当前硬解': 'mediacodec',
  '渲染丢帧': '0',
  '原片动态范围（Jellyfin）': 'HDR10',
  '当前屏幕支持的 HDR 格式': 'HDR10、HLG',
  '屏幕实际输出': '未确认（未取得安卓显示链路状态）',
  '播放器前向缓存上限': '64 MiB',
  '前向缓存': '8.4 秒',
  '额外信息': '下一版本的数据',
};

void main() {
  const panel = ValueKey('mobile-diagnostics-panel');
  for (final (label, size) in [
    ('横屏', const Size(932, 430)),
    ('竖屏', const Size(390, 844)),
    ('短横屏', const Size(720, 320)),
  ]) {
    testWidgets('$label shows key metrics and preserves grouped details',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var reads = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('打开'),
              onPressed: () => showMobileDiagnostics(
                context,
                read: () async {
                  reads++;
                  return _data;
                },
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final box = tester.getRect(find.byKey(panel));
      expect(box.height, lessThanOrEqualTo(size.height * .83));
      if (size.width > size.height) {
        expect(box.width, lessThanOrEqualTo(334));
        expect(box.left, greaterThan(size.width / 2));
      } else {
        expect(box.center.dx, closeTo(size.width / 2, 1));
      }
      expect(find.text('原画直放').hitTestable(), findsOneWidget);
      expect(find.text('3840 × 2160 · HEVC').hitTestable(), findsOneWidget);
      expect(find.text('8.4 秒').hitTestable(), findsOneWidget);
      expect(find.text('AAC · PCM').hitTestable(), findsOneWidget);
      expect(find.text('64 MiB'), findsNothing);
      expect(find.text('未确认（未取得安卓显示链路状态）'), findsNothing);
      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('音频'));
      await tester.pumpAndSettle();
      expect(find.text('未确认（未取得当前音频路由）'), findsOneWidget);
      expect(find.text('本机扬声器、HDMI'), findsOneWidget);
      await tester.tap(find.text('色彩'));
      await tester.pumpAndSettle();
      final detailsScroll = find.descendant(
          of: find.byKey(panel), matching: find.byType(Scrollable));
      final observedHdr = find.text('未确认（未取得安卓显示链路状态）');
      await tester.scrollUntilVisible(observedHdr, 50,
          scrollable: detailsScroll);
      expect(observedHdr.hitTestable(), findsOneWidget);
      await tester.scrollUntilVisible(find.text('缓存'), -50,
          scrollable: detailsScroll);
      await tester.tap(find.text('缓存'));
      await tester.pumpAndSettle();
      expect(find.text('64 MiB'), findsOneWidget);
      await tester.tap(find.text('其他'));
      await tester.pumpAndSettle();
      expect(find.text('下一版本的数据'), findsOneWidget);
      await tester.tap(find.byTooltip('返回诊断概览'));
      await tester.pumpAndSettle();
      expect(find.text('8.4 秒'), findsOneWidget);
      expect(reads, 1);
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
    });
  }

  testWidgets('colour tab copies the readback without private data',
      (tester) async {
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    const data = {
      ..._data,
      '链路观察': '滤镜出口仍为 HDR，渲染目标已报告 SDR。',
      '滤镜后色彩（mpv）': 'PQ · BT.2020',
      '屏幕声明的 HDR 亮度能力': '峰值 725.5 nit（非实时亮度）',
      'HDR 渲染目标峰值（mpv）': '800 nit（手动校准）',
      '片名': 'secret media name',
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: MobileDiagnosticsPanel(reading: Future.value(data))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制色彩诊断'), findsNothing);
    await tester.tap(find.text('色彩'));
    await tester.pumpAndSettle();
    expect(find.text('屏幕声明的 HDR 亮度能力'), findsOneWidget);
    expect(find.text('峰值 725.5 nit（非实时亮度）'), findsOneWidget);
    expect(find.text('800 nit（手动校准）'), findsOneWidget);
    final action = find.byTooltip('复制色彩诊断');
    final close = find.byTooltip('关闭播放诊断');
    expect(tester.getCenter(action).dy, tester.getCenter(close).dy);
    expect(tester.getCenter(action).dx, lessThan(tester.getCenter(close).dx));
    expect(find.text('复制色彩诊断'), findsNothing);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.byTooltip('色彩诊断已复制'), findsOneWidget);
    expect(copied, contains('滤镜后色彩（mpv）：PQ · BT.2020'));
    expect(copied, contains('屏幕声明的 HDR 亮度能力：峰值 725.5 nit（非实时亮度）'));
    expect(copied, contains('HDR 渲染目标峰值（mpv）：800 nit（手动校准）'));
    expect(copied, isNot(contains('secret media name')));
  });

  testWidgets('empty readback does not manufacture any playback metrics',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MobileDiagnosticsPanel(reading: Future.value({})),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('当前没有可用的播放数据'), findsOneWidget);
    expect(find.text('查看详情'), findsNothing);
  });
}

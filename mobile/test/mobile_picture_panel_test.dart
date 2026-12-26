import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_panel.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_shader.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_path.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_session.dart';

void main() {
  testWidgets('Android tone choices follow the acquired render window',
      (tester) async {
    var target = 'sdr';
    final settings = {
      'current-vo': 'libmpv',
      'video-out-params/gamma': 'pq',
      'video-out-params/primaries': 'bt.2020',
      'video-out-params/colormatrix': 'bt.2020-ncl',
      VideoToneMappingSession.property: 'auto',
    };
    Future<String> read(String key) async => settings[key] ?? '';
    final session = VideoToneMappingSession(
      readPath: () => readVideoToneMappingPath(read,
          gpuNextSurface: true, windowTarget: target),
      read: read,
      write: (key, value) async => settings[key] = value,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MobilePicturePanel(tuning: null, toneMapping: session)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('当前路径：HDR10 → SDR（渲染目标）'), findsOneWidget);
    await tester.tap(find.text('默认（还原）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BT.2446A').last);
    await tester.pumpAndSettle();
    expect(settings[VideoToneMappingSession.property], 'bt.2446a');

    target = 'pq';
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('当前路径：HDR10 → HDR10（渲染目标）'), findsOneWidget);
    expect(settings[VideoToneMappingSession.property], 'auto');
    await tester.tap(find.text('默认（还原）'));
    await tester.pumpAndSettle();
    expect(find.text('BT.2446A'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    session.stopWatching();
  });

  testWidgets('phone picture panel can apply a preset and restore exact values',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const original = (width: 1280, height: 720);
    const target = (width: 960, height: 540);
    final baseline = {
      'current-vo': 'gpu',
      'options/scale': 'bilinear',
      'options/dscale': '',
      'options/cscale': '',
      'options/deband': 'no',
      'options/dither-depth': 'auto',
      'options/hdr-compute-peak': 'auto',
    };
    final values = Map.of(baseline);
    final sizes = <MobilePictureSize>[];
    final shaderPaths = <String>{};
    final tuning = MobilePictureQuality(
        current: () => true,
        read: (key) async => values[key] ?? '',
        write: (key, value) async {
          values[key] = value;
        },
        originalSize: () => original,
        targetSize: () => target,
        resize: (size) async {
          sizes.add(size);
          return true;
        },
        changeShader: (path, enabled) async {
          if (enabled) {
            shaderPaths.add(path);
          } else {
            shaderPaths.remove(path);
          }
          return true;
        });
    addTearDown(tuning.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MobilePicturePanel(
          tuning: tuning,
          pickShader: () async =>
              MobilePictureShader('test.glsl', '/test.glsl', () async {}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('缩小'), findsOneWidget);
    expect(find.text('输出抖动'), findsNothing);
    expect(find.text('第三方 Shader'), findsNothing);
    for (final label in ['省电', '均衡', '高画质', '极致']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('极致'));
    await tester.pumpAndSettle();
    expect(values['options/scale'], 'ewa_lanczos');
    expect(values['options/deband'], 'yes');
    expect(values['options/dither-depth'], 'auto');
    expect(sizes, [target]);
    expect(shaderPaths, isEmpty);
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();
    expect(shaderPaths, {'/test.glsl'});
    expect(find.text('test.glsl'), findsOneWidget);
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(values, baseline);
    expect(sizes, [target, original]);
    expect(shaderPaths, isEmpty);
    expect(find.text('第三方 Shader'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

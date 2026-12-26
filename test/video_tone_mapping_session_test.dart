import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_tone_mapping.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_path.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_session.dart';

const pq = <String, String>{
  'current-vo': 'gpu-next',
  'video-out-params/gamma': 'pq',
  'video-out-params/primaries': 'bt.2020',
  'video-out-params/colormatrix': 'bt.2020-ncl',
  'video-target-params/gamma': 'pq',
  'video-target-params/primaries': 'bt.2020',
};
const targetGamma = 'video-target-params/gamma';
const curve = VideoToneMappingSession.property;
const bt2446 = VideoToneMapping.bt2446a;
const st2094 = VideoToneMapping.st2094_40;

Future<VideoToneMappingPath> path(Map<String, String> values,
        {String? androidTarget, bool compatibleBase = false}) =>
    readVideoToneMappingPath((key) async => values[key] ?? '',
        gpuNextSurface: androidTarget != null,
        windowTarget: androidTarget,
        compatibleBase: compatibleBase);

void main() {
  test(
      'HDR10 choices follow the actual render target, not the panel capability',
      () async {
    final hdr = await path(pq);
    expect(hdr.label, 'HDR10 → HDR10（渲染目标）');
    expect(hdr.choices, [
      VideoToneMapping.original,
      VideoToneMapping.spline,
      VideoToneMapping.bt2390
    ]);
    final sdr = await path({...pq, targetGamma: 'srgb'});
    expect(sdr.label, 'HDR10 → SDR（渲染目标）');
    expect(sdr.choices, [...hdr.choices, bt2446]);
    expect((await path({...pq, targetGamma: ''})).choices, isEmpty);
    expect((await path({...pq, targetGamma: 'linear'})).choices, isEmpty);
  });

  test('HDR10+ needs renderer-input metadata and a confirmed HDR10 target',
      () async {
    expect((await path({...pq, 'video-params/scene-max-r': '500'})).choices,
        isNot(contains(st2094)));
    expect((await path({...pq, 'video-out-params/max-pq-y': '0.5'})).choices,
        isNot(contains(st2094)));
    final plus = {...pq, 'video-out-params/scene-max-g': '500'};
    expect((await path(plus)).choices, contains(st2094));
    expect((await path({...plus, targetGamma: 'srgb'})).choices,
        isNot(contains(st2094)));
    expect((await path({...plus, 'video-target-params/primaries': ''})).choices,
        isNot(contains(st2094)));
  });

  test('HLG and Dolby processing only expose their valid conversion choices',
      () async {
    const basic = [VideoToneMapping.original, VideoToneMapping.spline];
    final hlg = {...pq, 'video-out-params/gamma': 'hlg'};
    expect((await path(hlg)).choices, basic);
    expect((await path({...hlg, targetGamma: 'srgb'})).choices, basic);
    expect((await path({...hlg, targetGamma: 'hlg'})).choices, isEmpty);
    final dolby = await path({
      ...pq,
      targetGamma: 'srgb',
      'video-out-params/colormatrix': 'dolbyvision',
      'video-out-params/scene-max-r': '500'
    });
    expect(dolby.choices, basic);
    expect(dolby.label, '杜比色彩处理 → SDR（渲染目标）');
  });

  test('SDR and other renderers do not offer HDR curves', () async {
    final sdr = {...pq, 'video-out-params/gamma': 'srgb'};
    expect((await path(sdr)).choices, isEmpty); // SDR in a PQ container
    expect((await path({...sdr, targetGamma: 'srgb'})).choices, isEmpty);
    expect((await path({...pq, 'current-vo': 'gpu'})).choices, isEmpty);
    final renderApi = {...pq, 'current-vo': 'libmpv'};
    expect((await path(renderApi)).choices, isEmpty);
    final base =
        await path(renderApi, androidTarget: 'sdr', compatibleBase: true);
    expect(base.choices, contains(bt2446));
    expect(base.label, 'HDR10 → SDR（兼容底层 · 渲染目标）');
  });

  test('apply revalidates stale paths, and restores when choice stops applying',
      () async {
    final values = {...pq, targetGamma: 'srgb', curve: 'hable'};
    final writes = <String>[];
    final session = VideoToneMappingSession(
      readPath: () => path(values),
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        expect(key, curve);
        writes.add(value);
        values[key] = value;
      },
    );
    final offered = await session.snapshot();
    expect(writes, isEmpty);
    values[targetGamma] = 'pq';
    expect(
        await session.select(bt2446, offered.path, current: () => true), false);
    expect(writes, isEmpty);
    values[targetGamma] = 'srgb';
    expect(
        await session.select(bt2446, offered.path, current: () => true), true);
    expect((await session.snapshot()).selected(bt2446), true);
    values[targetGamma] = 'pq';
    expect(await session.reconcile(current: () => true), true);
    expect(writes, ['bt.2446a', 'hable']);
    expect(session.hasOverride, false);
  });

  test('entry reset serializes behind an in-flight write and restores baseline',
      () async {
    final values = {...pq, targetGamma: 'srgb', curve: 'auto'};
    final started = Completer<void>();
    final finish = Completer<void>();
    final session = VideoToneMappingSession(
      readPath: () => path(values),
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        if (value == 'bt.2446a') {
          started.complete();
          await finish.future;
        }
        values[key] = value;
      },
    );
    final offered = await session.snapshot();
    var current = true;
    final apply = session.select(bt2446, offered.path, current: () => current);
    await started.future;
    current = false;
    final reset = session.reset();
    finish.complete();
    expect(await apply, false);
    expect(await reset, true);
    expect(values[curve], 'auto');
    expect(session.hasOverride, false);
  });
}

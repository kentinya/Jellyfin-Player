import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_mpv_hdr_subtitles.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_failure.dart';

void main() {
  test('explicit FFmpeg soft mode does not accept a hardware decoder', () {
    bool accepts(String decoder, String pixels, String matrix) =>
        MobileDolbyQuality.acceptsProcessedFrame(
          5,
          'libmpv',
          decoder,
          pixels,
          matrix,
          software: true,
          localDolbyProcessing: true,
        );
    expect(accepts('no', 'yuv420p10le', 'dolbyvision'), isTrue);
    expect(accepts('mediacodec-copy', 'p010le', 'dolbyvision'), isFalse);
    expect(accepts('no', '', 'dolbyvision'), isFalse);
    expect(accepts('no', 'yuv420p10le', 'bt.2020-ncl'), isFalse);
  });

  test(
      'every local Dolby route requires the matrix and a reported pixel format',
      () {
    for (final profile in [4, 5, 7, 8, 10]) {
      bool accepts(String pixel, String matrix) =>
          MobileDolbyQuality.acceptsProcessedFrame(
            profile,
            'libmpv',
            'no',
            pixel,
            matrix,
            software: true,
            localDolbyProcessing: true,
          );
      expect(accepts('yuv420p10le', 'dolbyvision'), isTrue);
      expect(accepts('yuv420p10le', 'bt.2020-ncl'), isFalse);
      expect(accepts('yuv420p', 'dolbyvision'), isTrue);
      expect(accepts('', 'dolbyvision'), isFalse);
    }
  });
  testWidgets('SDR Dolby base enables video and verifies a submitted SDR frame',
      (tester) async {
    const channel = MethodChannel('quality-test');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'acquireMpvPq' => 'sdr',
        'pqShown' => true,
        _ => null,
      },
    );
    final values = <String, String>{
      'vid': 'no',
      'current-vo': 'libmpv',
      'hwdec-current': 'mediacodec-copy',
      'video-out-params/gamma': 'bt.1886',
      'video-out-params/pixelformat': 'nv12',
    };
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        values[key] = value;
      },
      stop: () async {},
      current: () => true,
      onLost: () {},
    );
    expect(
        await quality.start(MobileHdrFormat.sdrBase, const {}, () async {
          expect(values['vid'], 'auto');
          expect(values['options/hwdec'], 'mediacodec-copy');
          expect(values['options/hwdec-software-fallback'], 'no');
          expect(values['options/vf'], 'format=dolbyvision=no');
          expect(values['options/inverse-tone-mapping'], isNull);
          expect(values['options/target-peak'], '100');
          expect(quality.hdrTargetPeak, isNull);
        },
            gpuNext: true,
            displayModes: const ['sdr'],
            dolbyBaseOnly: true,
            hdrPeakOverrideNits: 900),
        isNull);
    expect(await quality.close(), isTrue);
    expect(quality.nativeHdrSubtitles, isFalse);
    expect(values.containsKey('options/sub-hdr-peak'), isFalse);
    expect(values['vid'], 'no');
  });

  for (final (software, manual, system, peak, source) in [
    (false, 800, 650.5, 800, '手动校准'),
    (true, null, 650.5, 651, '系统报告'),
    (false, null, -1.0, 1000, '兼容默认'),
  ]) {
    test(
        'SDR to HDR uses $source peak (software=$software) and restores options',
        () async {
      const channel = MethodChannel('sdr-pq-quality-test');
      const displayChannel =
          MethodChannel('app.jellyfincinema/android_video_capabilities');
      final messenger =
          TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      var displayReads = 0;
      messenger.setMockMethodCallHandler(displayChannel, (call) async {
        expect(call.method, 'displayHdrSnapshot');
        displayReads++;
        return {
          'types': [2],
          'modeSpecific': true,
          'desiredMaxLuminance': system,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(displayChannel, null));
      final checkedFirstFrame = Completer<void>();
      var submitted = false;
      var released = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'acquireMpvPq':
            expect(call.arguments['gpuNext'], isTrue);
            expect(call.arguments['modes'], ['pq']);
            return 'pq';
          case 'pqShown':
            final shown = submitted;
            if (!checkedFirstFrame.isCompleted) checkedFirstFrame.complete();
            return shown;
          case 'releaseMpvPq':
            released = true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final values = <String, String>{
        'current-vo': 'libmpv',
        'hwdec-current': software ? 'no' : 'mediacodec-copy',
        'video-out-params/gamma': 'bt.1886',
        'video-out-params/colormatrix': 'bt.709',
        'video-out-params/pixelformat': 'nv12',
        'options/scale': 'bilinear',
        'options/tone-mapping': 'auto',
        'options/inverse-tone-mapping': 'no',
        'options/target-trc': 'auto',
        'options/target-prim': 'auto',
        'options/target-peak': 'auto',
        'mute': 'no',
      };
      final quality = MobileDolbyQuality(
        channel: channel,
        handle: 1,
        read: (key) async => values[key] ?? '',
        write: (key, value) async => values[key] = value,
        stop: () async {},
        current: () => true,
        onLost: () {},
        loadSubtitleFont: () async => null,
      );
      final opening = quality
          .start(MobileHdrFormat.sdrBase, {if (!software) 'scale': 'lanczos'},
              () async {
        expect(values['options/vo'], 'libmpv');
        expect(values['options/hwdec'], software ? 'no' : 'mediacodec-copy');
        expect(
            values['options/hwdec-software-fallback'], software ? 'yes' : 'no');
        expect(values['options/scale'], software ? 'bilinear' : 'lanczos');
        expect(values['options/tone-mapping'], 'spline');
        expect(values['options/inverse-tone-mapping'], 'yes');
        expect(values['options/target-trc'], 'pq');
        expect(values['options/target-prim'], 'bt.2020');
        expect(values['options/target-peak'], '$peak');
        expect(quality.hdrTargetPeak?.label, '$peak nit（$source）');
      },
              gpuNext: true,
              sdrToHdr: true,
              software: software,
              hdrPeakOverrideNits: manual);

      await checkedFirstFrame.future.timeout(const Duration(seconds: 2));
      expect(values['mute'], 'yes');
      submitted = true;
      expect(await opening, isNull);
      expect(displayReads, manual == null ? 1 : 0);
      expect(quality.outputTransfer, 'pq');
      expect(values['mute'], 'no');
      expect(await quality.close(), isTrue);
      expect(released, isTrue);
      expect(values['options/scale'], 'bilinear');
      expect(values['options/tone-mapping'], 'auto');
      expect(values['options/inverse-tone-mapping'], 'no');
      expect(values['options/target-trc'], 'auto');
      expect(values['options/target-prim'], 'auto');
      expect(values['options/target-peak'], 'auto');
    });
  }

  test(
      'a PQ window submission does not qualify an HDR frame for SDR conversion',
      () async {
    const channel = MethodChannel('sdr-pq-input-check');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'acquireMpvPq' => 'pq',
        'pqShown' => true,
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final values = <String, String>{
      'current-vo': 'libmpv',
      'hwdec-current': 'mediacodec-copy',
      'video-out-params/gamma': 'pq',
      'video-out-params/colormatrix': 'bt.2020-ncl',
      'video-out-params/pixelformat': 'p010',
    };
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => values[key] ?? '',
      write: (key, value) async => values[key] = value,
      stop: () async {},
      current: () => true,
      onLost: () {},
      loadSubtitleFont: () async => null,
      verifyLimit: const Duration(milliseconds: 100),
      poll: const Duration(milliseconds: 5),
    );
    final issue = await quality.start(MobileHdrFormat.sdrBase, {}, () async {},
        gpuNext: true, sdrToHdr: true);
    expect(issue?.kind, MobileStartupFailure.outputChainUnavailable);
    expect(values['mute'], 'yes');
    expect(await quality.close(), isTrue);
  });

  test('an ARM64 tagged handle survives the signed method-channel round trip',
      () {
    const tagged = 0xb400000012345678;
    const codec = StandardMessageCodec();
    final decoded = codec.decodeMessage(codec.encodeMessage(tagged)) as int;
    expect(decoded.isNegative, isTrue);
    expect(decoded, tagged);
    expect(MobileDolbyQuality.hasNativeHandle(decoded), isTrue);
    expect(MobileDolbyQuality.hasNativeHandle(0), isFalse);
  });

  test('compatible base uses the existing open file and a new frame', () async {
    const channel = MethodChannel('dolby-fallback-test');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    final checkedOldFrame = Completer<void>();
    var frameCountReads = 0;
    var submittedFrames = 1;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'mpvFrameCount' && ++frameCountReads == 3) {
        checkedOldFrame.complete();
      }
      return switch (call.method) {
        'acquireMpvPq' => 'pq',
        'pqShown' => true,
        'mpvFrameCount' => submittedFrames,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final values = <String, String>{
      'current-vo': 'libmpv',
      'hwdec-current': 'no',
      'video-out-params/gamma': 'pq',
      'video-out-params/pixelformat': 'yuv420p10le',
      'video-out-params/colormatrix': 'dolbyvision',
      'options/vf': 'original',
    };
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        values[key] = value;
        if (key == 'options/vf') {
          values['video-out-params/colormatrix'] = 'bt.2020-ncl';
          values['video-out-params/pixelformat'] = 'yuv420p10le';
        }
      },
      stop: () async {},
      current: () => true,
      onLost: () {},
      verifyLimit: const Duration(milliseconds: 200),
    );
    var opens = 0;
    var completed = false;
    final start = quality.start(MobileHdrFormat.hdr10, const {}, () async {
      opens++;
      expect(values['options/vf'], 'original');
      values['video-out-params/pixelformat'] = 'nv12';
    },
        gpuNext: true,
        dolbyProfile: 7,
        software: true,
        compatibleDolbyBase: MobileHdrFormat.hdr10).then((result) {
      completed = true;
      return result;
    });

    await checkedOldFrame.future.timeout(const Duration(seconds: 10));
    expect(values['options/vf'], 'format=dolbyvision=no:enhancement-layer=no');
    expect(completed, isFalse);
    submittedFrames++;
    expect(await start, isNull);
    expect(quality.usedCompatibleBase, isTrue);
    expect(opens, 1);
    expect(await quality.close(), isTrue);
    expect(values['options/vf'], 'original');
  });

  testWidgets('HDR10 software rendering accepts a submitted PQ 4:2:2 frame',
      (tester) async {
    const channel = MethodChannel('prores-quality-test');
    const displayChannel =
        MethodChannel('app.jellyfincinema/android_video_capabilities');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(displayChannel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(displayChannel, null));
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'acquireMpvPq' => 'pq',
        'pqShown' => true,
        _ => null,
      },
    );
    final values = <String, String>{
      'current-vo': 'libmpv',
      'hwdec-current': 'no',
      'video-out-params/gamma': 'pq',
      'video-out-params/pixelformat': 'yuv422p10le',
      'video-out-params/colormatrix': 'bt.2020-ncl',
      'options/sub-hdr-peak': 'auto',
      'options/sub-color': '#FFFFFFFF',
      'options/sub-outline-color': '#FF000000',
      'options/sub-outline-size': '1.65',
      'options/sub-shadow-offset': '0',
      'options/sub-border-style': 'outline-and-shadow',
      'options/sub-visibility': 'no',
      'options/secondary-sub-visibility': 'no',
    };
    final diagnostics = <String>[];
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        values[key] = value;
      },
      stop: () async {},
      current: () => true,
      onLost: () {},
      diagnostic: diagnostics.add,
      loadSubtitleFont: () async =>
          MobileMpvSubtitleFont('/tmp/fonts', 'Noto Sans CJK SC', () async {}),
    );
    expect(
        await quality.start(MobileHdrFormat.hdr10, const {}, () async {
          expect(values['options/hwdec'], 'no');
          expect(values['options/hwdec-software-fallback'], 'yes');
          expect(values['options/target-trc'], 'pq');
          expect(values['options/target-peak'], '1000');
          expect(values['options/sub-hdr-peak'], '300');
          expect(quality.nativeHdrSubtitles, isTrue);
        }, gpuNext: true, software: true, verifyInputTransfer: true),
        isNull);
    expect(diagnostics, [
      'libmpv renderer-acquired gpuNext=true output=pq',
      'libmpv native HDR subtitles enabled=true',
      'libmpv open-command-complete software=true',
      startsWith('libmpv input-format-ready elapsedMs='),
      'libmpv video-output pixel=yuv422p10le transfer=pq',
      'libmpv GPU first-frame submitted',
      'libmpv startup verified',
    ]);
    expect(await quality.close(), isTrue);
    expect(values['options/sub-visibility'], 'no');
    expect(values['options/sub-hdr-peak'], 'auto');
  });

  test('libmpv classifies confirmed read, parser and audio evidence', () {
    for (final (message, expected) in [
      ('HTTP error 403 Forbidden', MobileStartupFailure.readError),
      ('tcp: Connection refused', MobileStartupFailure.readError),
      ('error parsing container', MobileStartupFailure.containerInvalid),
      (
        'Could not open/initialize audio device',
        MobileStartupFailure.audioFailed
      ),
      ('timed out', null),
      ('EOF', null),
    ]) {
      expect(
          MobileDolbyQuality.confirmedPlayerFailure(message)?.kind, expected);
    }
  });

  test('libmpv logs the failing surface request and startup exit stage',
      () async {
    const channel = MethodChannel('libmpv-surface-check-failure');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'acquireMpvPq') return 'pq';
      if (call.method == 'pqShown') {
        throw PlatformException(code: 'surface-check');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final properties = <String, String>{
      'current-tracks/video/decoder': 'hevc',
    };
    final logs = <String>[];
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => properties[key] ?? '',
      write: (key, value) async {
        properties[key] = value;
      },
      stop: () async {},
      current: () => true,
      onLost: () {},
      diagnostic: logs.add,
    );
    expect(
        await quality.start(MobileHdrFormat.hdr10, const {}, () async {},
            gpuNext: true, software: true),
        isNotNull);
    expect(
        logs,
        contains(startsWith(
            'libmpv surface-check failed method=pqShown type=PlatformException')));
    expect(logs,
        contains(startsWith('libmpv startup exit stage=first-frame-check')));
    expect(await quality.close(), isTrue);
  });

  test('libmpv keeps reading when cache advances before the video decoder',
      () async {
    const channel = MethodChannel('libmpv-slow-startup-input');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'acquireMpvPq') return 'sdr';
      if (call.method == 'pqShown') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final values = {'current-vo': 'libmpv', 'hwdec-current': 'no'};
    var cacheUpdates = 0;
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async {
        if (key == 'demuxer-cache-time') {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          if (++cacheUpdates == 5) {
            values['current-tracks/video/decoder'] = 'mpeg2video';
            values['video-out-params/pixelformat'] = 'yuv420p';
          }
          return '$cacheUpdates';
        }
        return values[key] ?? '';
      },
      write: (key, value) async => values[key] = value,
      stop: () async {},
      current: () => true,
      onLost: () {},
      inputLimit: const Duration(milliseconds: 100),
      verifyLimit: const Duration(milliseconds: 100),
      poll: const Duration(milliseconds: 5),
    );
    expect(
      await quality.start(MobileHdrFormat.sdrBase, const {}, () async {},
          gpuNext: true, displayModes: const ['sdr'], software: true),
      isNull,
    );
    expect(cacheUpdates, 6);
    expect(await quality.close(), isTrue);
  });

  test('libmpv waits for the next presentation poll after a timeout', () async {
    const channel = MethodChannel('libmpv-surface-check-timeout');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    var polls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'acquireMpvPq') return 'sdr';
      if (call.method == 'pqShown') {
        if (++polls == 1) return Completer<bool>().future;
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final properties = {
      'current-vo': 'libmpv',
      'hwdec-current': 'no',
      'video-out-params/pixelformat': 'yuv420p',
    };
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => properties[key] ?? '',
      write: (key, value) async => properties[key] = value,
      stop: () async {},
      current: () => true,
      onLost: () {},
    );
    expect(
        await quality.start(MobileHdrFormat.sdrBase, const {}, () async {},
            gpuNext: true, displayModes: const ['sdr'], software: true),
        isNull);
    expect(polls, 2);
    expect(await quality.close(), isTrue);
  });

  test('only a proven loss at hardware decode makes HDR retryable', () async {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const channel = MethodChannel('hdr-hardware-input-transfer');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'acquireMpvPq') return 'pq';
      if (call.method == 'pqShown') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    for (final (pixel, expected) in [
      ('nv12', MobileStartupFailure.decoderOrNoFrame),
      ('p010', MobileStartupFailure.outputChainUnavailable),
    ]) {
      var inspected = false;
      final values = {
        'current-vo': 'libmpv',
        'hwdec-current': 'mediacodec-copy',
        'video-out-params/gamma': 'bt.1886',
        'video-out-params/pixelformat': pixel,
      };
      final quality = MobileDolbyQuality(
        channel: channel,
        handle: 1,
        read: (key) async {
          if (key == 'video-params/pixelformat') {
            inspected = true;
            return pixel;
          }
          return values[key] ?? '';
        },
        write: (name, value) async => values[name] = value,
        stop: () async {},
        current: () => !inspected,
        onLost: () {},
      );
      final issue = await quality.start(
        MobileHdrFormat.hdr10,
        const {},
        () async {},
        gpuNext: true,
        verifyInputTransfer: true,
      );
      expect(issue?.kind, expected);
      expect(await quality.close(), isTrue);
    }
  });

  test('declared PQ repairs an untagged 10-bit frame and verifies a new swap',
      () async {
    const channel = MethodChannel('hdr-declared-pq');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    var frames = 1;
    final staleFrameChecked = Completer<void>();
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'acquireMpvPq') return 'pq';
      if (call.method == 'pqShown') return true;
      if (call.method == 'mpvFrameCount') {
        if (++reads == 2) staleFrameChecked.complete();
        return frames;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final values = {
      'current-vo': 'libmpv',
      'hwdec-current': 'no',
      'video-dec-params/gamma': 'auto',
      'video-out-params/gamma': 'bt.1886',
      'video-out-params/pixelformat': 'yuv420p10',
      'options/vf': 'format=colorlevels=limited',
    };
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        values[key] = value;
        if (key == 'options/vf') values['video-out-params/gamma'] = 'pq';
      },
      stop: () async {},
      current: () => true,
      onLost: () {},
    );
    var completed = false;
    final opened = quality
        .start(
      MobileHdrFormat.hdr10,
      const {},
      () async {},
      gpuNext: true,
      software: true,
      verifyInputTransfer: true,
      declaredBt2020Pq: true,
    )
        .then((result) {
      completed = true;
      return result;
    });
    await staleFrameChecked.future.timeout(const Duration(seconds: 3));
    expect(completed, isFalse);
    expect(values['options/vf'],
        'format=gamma=pq:primaries=bt.2020:colormatrix=bt.2020-ncl,format=colorlevels=limited');
    frames++;
    expect(await opened, isNull);
    expect(await quality.close(), isTrue);
    expect(values['options/vf'], 'format=colorlevels=limited');
  });

  test('SDR quality accepts copy frames without Dolby metadata', () {
    expect(
        MobileDolbyQuality.acceptsProcessedFrame(
          null,
          'libmpv',
          'mediacodec-copy',
          'nv12',
          'bt.709',
        ),
        isTrue);
    expect(
        MobileDolbyQuality.acceptsProcessedFrame(
          null,
          'libmpv',
          'no',
          'nv12',
          'bt.709',
        ),
        isFalse);
  });

  test('HDR quality accepts only a matching 10-bit compatible base on mpv copy',
      () {
    bool accepts(MobileHdrFormat base, String transfer,
            {String vo = 'libmpv',
            String hwdec = 'mediacodec-copy',
            String pix = 'p010le'}) =>
        MobileDolbyQuality.acceptsFrame(base, vo, hwdec, transfer, pix);

    expect(accepts(MobileHdrFormat.hdr10, 'pq'), isTrue);
    expect(accepts(MobileHdrFormat.hlg, 'hlg'), isTrue);
    expect(accepts(MobileHdrFormat.hdr10, 'hlg'), isFalse);
    expect(accepts(MobileHdrFormat.hdr10, 'pq', pix: 'nv12'), isFalse);
    expect(accepts(MobileHdrFormat.hdr10, 'pq', vo: 'gpu'), isFalse);
    expect(accepts(MobileHdrFormat.hdr10, 'pq', hwdec: 'no'), isFalse);
    expect(accepts(MobileHdrFormat.dolby5, 'pq'), isFalse);
    expect(accepts(MobileHdrFormat.sdrBase, 'bt.1886'), isFalse);
  });
}

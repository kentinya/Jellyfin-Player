import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';

void main() {
  test('explicit FFmpeg soft mode does not accept a hardware decoder', () {
    bool accepts(String decoder, String pixels, String matrix) =>
        MobileDolbyQuality.acceptsProcessedFrame(
          5, 'libmpv', decoder, pixels, matrix,
          manualSoftware: true, trustDolbyFrameMetadata: true,
        );
    expect(accepts('no', 'yuv420p10le', 'dolbyvision'), isTrue);
    expect(accepts('mediacodec-copy', 'p010le', 'dolbyvision'), isFalse);
    expect(accepts('no', '', 'dolbyvision'), isFalse);
    expect(accepts('no', 'yuv420p10le', 'bt.2020-ncl'), isFalse);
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
      write: (key, value) async { values[key] = value; },
      stop: () async {},
      current: () => true,
      onLost: () {},
    );
    expect(await quality.start(MobileHdrFormat.sdrBase, const {}, () async {
      expect(values['vid'], 'auto');
      expect(values['options/hwdec'], 'mediacodec-copy');
      expect(values['options/hwdec-software-fallback'], 'no');
      expect(values['options/vf'], 'format=dolbyvision=no');
    }, gpuNext: true, displayModes: const ['sdr'], dolbyBaseOnly: true), isTrue);
    expect(await quality.close(), isTrue);
    expect(values['vid'], 'no');
  });

  test('an ARM64 tagged handle survives the signed method-channel round trip', () {
    const tagged = 0xb400000012345678;
    const codec = StandardMessageCodec();
    final decoded = codec.decodeMessage(codec.encodeMessage(tagged)) as int;
    expect(decoded.isNegative, isTrue);
    expect(decoded, tagged);
    expect(MobileDolbyQuality.hasNativeHandle(decoded), isTrue);
    expect(MobileDolbyQuality.hasNativeHandle(0), isFalse);
  });

  testWidgets('HDR10 software rendering accepts a submitted PQ 4:2:2 frame',
      (tester) async {
    const channel = MethodChannel('prores-quality-test');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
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
    };
    final diagnostics = <String>[];
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: 1,
      read: (key) async => values[key] ?? '',
      write: (key, value) async { values[key] = value; },
      stop: () async {},
      current: () => true,
      onLost: () {},
      diagnostic: diagnostics.add,
    );
    expect(await quality.start(MobileHdrFormat.hdr10, const {}, () async {
      expect(values['options/hwdec'], 'no');
      expect(values['options/hwdec-software-fallback'], 'yes');
      expect(values['options/target-trc'], 'pq');
    }, gpuNext: true, manualSoftware: true, verifyInputTransfer: true), isTrue);
    expect(diagnostics, [
      'libmpv renderer-acquired gpuNext=true output=pq',
      'libmpv open-command-complete software=true',
      'libmpv video-output pixel=yuv422p10le transfer=pq',
      'libmpv GPU first-frame submitted',
      'libmpv startup verified',
    ]);
    expect(await quality.close(), isTrue);
  });

  test('a non-network player error does not abort the quality first-frame check', () {
    expect(MobileDolbyQuality.abortOnPlayerError(networkFailure: false), isFalse);
    expect(MobileDolbyQuality.abortOnPlayerError(networkFailure: true), isTrue);
  });

  test('SDR quality accepts copy frames without Dolby metadata', () {
    expect(MobileDolbyQuality.acceptsProcessedFrame(
      null, 'libmpv', 'mediacodec-copy', 'nv12', 'bt.709',
    ), isTrue);
    expect(MobileDolbyQuality.acceptsProcessedFrame(
      null, 'libmpv', 'no', 'nv12', 'bt.709',
    ), isFalse);
  });

  test('HDR quality accepts only a matching 10-bit compatible base on mpv copy', () {
    bool accepts(MobileHdrFormat base, String transfer,
        {String vo = 'libmpv', String hwdec = 'mediacodec-copy',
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

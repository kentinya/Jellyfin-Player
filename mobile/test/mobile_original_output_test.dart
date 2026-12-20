import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_original_output.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

MediaTrackInfo video(String range, {int? profile, int? base}) =>
    MediaTrackInfo.fromJson({
      'Type': 'Video',
      'Codec': profile == 10 ? 'av1' : 'hevc',
      'Profile': profile == 10 ? 'Main' : 'Main 10',
      'BitDepth': 10,
      'Width': 1920,
      'Height': 1080,
      'AverageFrameRate': 24.0,
      'VideoRangeType': range,
      'ColorPrimaries': 'bt2020',
      'ColorTransfer': range == 'SDR' || range == 'DOVIWithSDR'
          ? 'bt709'
          : range == 'HLG' || range == 'DOVIWithHLG'
              ? 'arib-std-b67'
              : 'smpte2084',
      'DvProfile': profile,
      'DvBlSignalCompatibilityId': base,
    });

void main() {
  test(
      'engine order has one fallback, and picture processing never calls Media3',
      () async {
    for (final (quality, media3Ready, mpvReady, expected) in [
      (true, false, false, ['libmpv']),
      (true, false, true, ['libmpv']),
      (false, true, false, ['Media3']),
      (false, false, false, ['Media3', 'libmpv retry']),
      (false, false, true, ['Media3', 'libmpv retry']),
    ]) {
      final attempts = <String>[];
      final ready = await startOriginalVideo(
        pictureProcessing: quality,
        current: () => true,
        tryMedia3: () async {
          attempts.add('Media3');
          return media3Ready;
        },
        tryMpv: ({required retry}) async {
          attempts.add(retry ? 'libmpv retry' : 'libmpv');
          return mpvReady;
        },
      );
      expect(attempts, expected);
      expect(ready, (quality ? false : media3Ready) || mpvReady);
    }
  });

  test('leaving after Media3 failure cancels the one libmpv retry', () async {
    var current = true;
    expect(
        await startOriginalVideo(
          pictureProcessing: false,
          current: () => current,
          tryMedia3: () async {
            current = false;
            return false;
          },
          tryMpv: ({required retry}) async => fail('should not retry'),
        ),
        isFalse);
  });

  test('SDR uses confirmed hardware or system software and obeys PQ support',
      () async {
    for (final (hardware, soft, displays) in [
      (true, true, {2}),
      (false, true, {2}),
      (false, true, <int>{}),
      (false, false, <int>{}),
    ]) {
      final original = video('SDR');
      final media3 = await media3OriginalOutput(original,
          displays: displays,
          convertSdr: true,
          preferSoftware: false,
          supportsSystemSoftware: () async => soft,
          supportsHardwareVideo: () async => hardware,
          supportsHardwareHdr: (_) async => false);
      if (!hardware && !soft) {
        expect(media3, isNull);
      } else {
        expect(media3?.software, !hardware);
        expect(media3?.sdrToHdr, displays.contains(2));
      }
      expect(
          mpvOriginalOutput(original,
                  displays: displays, convertSdr: true, software: false)
              ?.sdrToHdr,
          displays.contains(2));
    }
  });

  test('confirmed hardware is checked before probing system software',
      () async {
    final checks = <String>[];
    final output = await media3OriginalOutput(
      video('SDR'),
      displays: {},
      convertSdr: false,
      preferSoftware: false,
      supportsHardwareVideo: () async {
        checks.add('hardware');
        return true;
      },
      supportsSystemSoftware: () async {
        checks.add('software');
        return true;
      },
      supportsHardwareHdr: (_) async => false,
    );
    expect(output?.software, isFalse);
    expect(checks, ['hardware']);
  });

  test('Media3 builds lacking P7 base extraction leave it to libmpv', () async {
    final original = video('DOVIWithELHDR10Plus', profile: 7, base: 6);
    final output = await media3OriginalOutput(
      original,
      displays: {2, 4},
      convertSdr: false,
      preferSoftware: false,
      supportsHardwareVideo: () async => false,
      supportsSystemSoftware: () async => true,
      supportsHardwareHdr: (_) async => true,
      media3P7Base: false,
    );
    expect(output, isNull);
    expect(
        mpvOriginalOutput(original,
                displays: {2, 4}, convertSdr: false, software: true)
            ?.hdr
            ?.output,
        MobileHdrFormat.hdr10);
  });

  test('dual P10 output selects verified native, HDR10+ or HDR10 in order',
      () async {
    final original = video('DOVIWithHDR10Plus', profile: 10, base: 1);
    Future<MobileOriginalOutput?> select(
            Set<int> displays, Set<MobileHdrFormat> supported,
            {bool software = false}) =>
        media3OriginalOutput(original,
            displays: displays,
            convertSdr: true,
            preferSoftware: software,
            supportsSystemSoftware: () async => software,
            supportsHardwareVideo: () async => false,
            supportsHardwareHdr: (format) async => supported.contains(format));
    const supported = {
      MobileHdrFormat.dolby10,
      MobileHdrFormat.hdr10Plus,
      MobileHdrFormat.hdr10
    };
    expect((await select({1, 2, 4}, supported))?.hdr?.output,
        MobileHdrFormat.dolby10);
    expect((await select({2, 4}, supported))?.hdr?.output,
        MobileHdrFormat.hdr10Plus);
    expect((await select({2}, supported))?.hdr?.output, MobileHdrFormat.hdr10);
    expect((await select({2, 4}, supported, software: true))?.hdr?.output,
        MobileHdrFormat.hdr10);
    expect(await select({}, supported), isNull);
    expect(
        mpvOriginalOutput(original,
                displays: {1, 2, 4}, convertSdr: true, software: true)
            ?.hdr
            ?.output,
        MobileHdrFormat.hdr10);
  });

  test('libmpv uses SDR base, maps PQ/HLG or processes P5 on SDR screens', () {
    for (final (original, toneMap) in [
      (video('HDR10'), true),
      (video('HLG'), true),
      (video('DOVIWithSDR', profile: 8, base: 2), false),
      (video('DOVI', profile: 5, base: 0), false),
    ]) {
      final output = mpvOriginalOutput(original,
          displays: {}, convertSdr: true, software: true);
      expect(output?.hdr?.output, MobileHdrFormat.sdrBase);
      expect(output?.hdr?.toneMapToSdr, toneMap);
      expect(output?.sdrToHdr, isFalse);
    }
    expect(
        mpvOriginalOutput(video('HLG'),
                displays: {2}, convertSdr: false, software: true)
            ?.hdr
            ?.output,
        MobileHdrFormat.sdrBase);
    expect(
        mpvOriginalOutput(video('DOVI', profile: 10, base: 0),
            displays: {}, convertSdr: false, software: true),
        isNull);
  });
}

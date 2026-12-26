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
  test('only eligible SDR conversion bypasses Media3 decoder probing',
      () async {
    for (final displays in [
      <int>{},
      {2},
      {3, 4}
    ]) {
      for (final convertSdr in [false, true]) {
        for (final software in [false, true]) {
          final expectedConversion = convertSdr && displays.contains(2);
          var decoderProbes = 0;
          Future<bool> supported() async {
            decoderProbes++;
            return true;
          }

          final original = video('SDR');
          final media3 = await media3OriginalOutput(original,
              displays: displays,
              convertSdr: convertSdr,
              software: software,
              supportsMedia3Software: (format) {
                expect(format, isNull);
                return supported();
              },
              supportsHardwareVideo: supported,
              supportsHardwareHdr: (_) async => fail('Not an HDR source'));
          expect(decoderProbes, expectedConversion ? 0 : 1);
          if (expectedConversion) {
            expect(media3, isNull);
          } else {
            expect(media3?.software, software);
            expect(media3?.sdrToHdr, isFalse);
          }
          final mpv = mpvOriginalOutput(original,
              displays: displays, convertSdr: convertSdr, software: software);
          expect(mpv?.sdrToHdr, expectedConversion);
          expect(mpv?.software, software);
        }
      }
    }
  });

  test('confirmed hardware is checked before probing Media3 software',
      () async {
    final checks = <String>[];
    final output = await media3OriginalOutput(
      video('SDR'),
      displays: {},
      convertSdr: false,
      software: false,
      supportsHardwareVideo: () async {
        checks.add('hardware');
        return true;
      },
      supportsMedia3Software: (_) async {
        checks.add('software');
        return true;
      },
      supportsHardwareHdr: (_) async => false,
    );
    expect(output?.software, isFalse);
    expect(checks, ['hardware']);
  });

  test('HDR and Dolby Media3 software use the same ordered output candidates',
      () async {
    for (final (track, format) in [
      (video('HDR10Plus'), MobileHdrFormat.hdr10Plus),
      (video('DOVI', profile: 5, base: 0), MobileHdrFormat.dolby5),
      (video('DOVIWithHDR10Plus', profile: 8, base: 1), MobileHdrFormat.hdr10),
    ]) {
      final checked = <MobileHdrFormat?>[];
      final output = await media3OriginalOutput(
        track,
        displays: {1, 2, 4},
        convertSdr: false,
        software: true,
        supportsMedia3Software: (candidate) async {
          checked.add(candidate);
          return candidate == format;
        },
        supportsHardwareVideo: () async => fail('manual software'),
        supportsHardwareHdr: (_) async => fail('manual software'),
      );
      expect(output?.hdr?.output, format);
      expect(output?.software, isTrue);
      expect(
          checked,
          format == MobileHdrFormat.hdr10
              ? [MobileHdrFormat.dolby8, MobileHdrFormat.hdr10Plus, format]
              : [format]);
    }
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
            software: software,
            supportsMedia3Software: (format) async =>
                software && format == MobileHdrFormat.hdr10,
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
  });

  test('P4, P5 and P10.0 share the local Dolby output path', () async {
    final original = MediaTrackInfo.fromJson({
      'Type': 'Video',
      'Codec': 'hevc',
      'Profile': 'Main 10',
      'BitDepth': 10,
      'Width': 3840,
      'Height': 2160,
      'AverageFrameRate': 23.976,
      'DvProfile': 4,
      'DvBlSignalCompatibilityId': 0,
      'BlPresentFlag': 1,
      'ElPresentFlag': 1,
      'RpuPresentFlag': 1,
    });
    expect(hdrSourceKind(original), MobileHdrSourceKind.dv4);
    Future<MobileOriginalOutput?> native(Set<int> displays, bool supportsP4) =>
        media3OriginalOutput(original,
            displays: displays,
            convertSdr: true,
            software: false,
            supportsMedia3Software: (format) async => false,
            supportsHardwareVideo: () async => fail('requires the P4 profile'),
            supportsHardwareHdr: (format) async =>
                supportsP4 && format == MobileHdrFormat.dolby4);
    expect((await native({1, 2}, true))?.hdr?.output, MobileHdrFormat.dolby4);
    expect(await native({1, 2}, false), isNull);
    expect(await native({2}, true), isNull);

    for (final (track, kind) in [
      (original, MobileHdrSourceKind.dv4),
      (video('DOVI', profile: 5, base: 0), MobileHdrSourceKind.dv5),
      (video('DOVI', profile: 10, base: 0), MobileHdrSourceKind.dv100),
    ]) {
      expect(mobileProcessedDisplayModes(kind, true, {1, 2, 3}),
          ['pq', 'hlg', 'sdr']);
      for (final (displays, expected) in [
        ({1, 2, 3}, MobileHdrFormat.hdr10),
        ({3}, MobileHdrFormat.hlg),
        (<int>{}, MobileHdrFormat.sdrBase),
      ]) {
        for (final software in [false, true]) {
          final output = mpvOriginalOutput(track,
              displays: displays, convertSdr: true, software: software);
          expect(output?.hdr?.source, kind);
          expect(output?.hdr?.output, expected);
          expect(output?.hdr?.localProcessed, isTrue);
          expect(output?.hdr?.baseLayer, isFalse);
          expect(output?.software, software);
          expect(output?.sdrToHdr, isFalse);
        }
      }
    }
  });

  test('compatible Dolby profiles keep a window usable by their base', () {
    for (final (track, profile, base) in [
      (video('DOVIWithEL', profile: 7, base: 6), 7, MobileHdrFormat.hdr10),
      (video('DOVIWithHDR10', profile: 8, base: 1), 8, MobileHdrFormat.hdr10),
      (video('DOVIWithSDR', profile: 8, base: 2), 8, MobileHdrFormat.sdrBase),
      (video('DOVIWithHLG', profile: 8, base: 4), 8, MobileHdrFormat.hlg),
      (video('DOVIWithHDR10', profile: 10, base: 1), 10, MobileHdrFormat.hdr10),
      (video('DOVIWithHLG', profile: 10, base: 4), 10, MobileHdrFormat.hlg),
    ]) {
      expect(mobileLocalDolbyProfile(hdrSourceKind(track)), profile);
      for (final (displays, expected) in [
        ({1, 2, 3, 4}, base),
        ({1, 4}, MobileHdrFormat.sdrBase),
        ({if (base == MobileHdrFormat.hlg) 2 else 3}, MobileHdrFormat.sdrBase),
      ]) {
        final route = mpvOriginalOutput(track,
            displays: displays, convertSdr: true, software: true);
        expect(route?.hdr?.output, expected);
        expect(route?.hdr?.localProcessed, isTrue);
        expect(route?.sdrToHdr, isFalse);
      }
    }
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';

void main() {
  final formats = <({
    String name,
    Map<String, dynamic> fields,
    bool hdr,
    bool dolby,
    bool profile81,
    String? label,
  })>[
    (
      name: 'SDR',
      fields: {
        'VideoRangeType': 'SDR',
        'ColorTransfer': 'bt709',
        'BitDepth': 8
      },
      hdr: false,
      dolby: false,
      profile81: false,
      label: null,
    ),
    (
      name: 'HDR10',
      fields: {
        'VideoRangeType': 'HDR10',
        'ColorTransfer': 'smpte2084',
        'BitDepth': 10
      },
      hdr: true,
      dolby: false,
      profile81: false,
      label: 'HDR10',
    ),
    (
      name: 'Dolby Vision P5',
      fields: {
        'DvProfile': 5,
        'DvBlSignalCompatibilityId': 0,
        'VideoRangeType': 'DOVI'
      },
      hdr: true,
      dolby: true,
      profile81: false,
      label: 'Dolby Vision P5',
    ),
    (
      name: 'Dolby Vision P7 with HDR10-compatible base',
      fields: {
        'DvProfile': 7,
        'DvBlSignalCompatibilityId': 6,
        'ElPresentFlag': 1,
        'VideoRangeType': 'DOVIWithHDR10'
      },
      hdr: true,
      dolby: true,
      profile81: false,
      label: 'Dolby Vision P7',
    ),
    (
      name: 'Dolby Vision P7 Level 6 (dvhe.07.06)',
      fields: {
        'DvProfile': 7,
        'DvLevel': 6,
        'DvBlSignalCompatibilityId': 6,
        'ElPresentFlag': 1,
        'VideoRangeType': 'DOVIWithHDR10'
      },
      hdr: true,
      dolby: true,
      profile81: false,
      label: 'Dolby Vision P7 · Level 6',
    ),
    (
      name: 'Dolby Vision P7 Level 7 is not inferred from the BL compatibility ID',
      fields: {
        'DvProfile': 7,
        'DvLevel': 7,
        'DvBlSignalCompatibilityId': 6,
        'VideoRangeType': 'DOVIWithHDR10'
      },
      hdr: true,
      dolby: true,
      profile81: false,
      label: 'Dolby Vision P7 · Level 7',
    ),
    (
      name: 'Dolby Vision P8.1',
      fields: {
        'DvProfile': 8,
        'DvLevel': 6,
        'DvBlSignalCompatibilityId': 1,
        'ElPresentFlag': 0,
        'VideoRangeType': 'DOVIWithHDR10'
      },
      hdr: true,
      dolby: true,
      profile81: true,
      label: 'Dolby Vision P8.1',
    ),
  ];

  for (final f in formats) {
    test('${f.name}: source identification cannot imply output format', () {
      final track = MediaTrackInfo.fromJson({'Type': 'Video', ...f.fields});
      expect(track.isHdr, f.hdr);
      expect(track.isDolbyVision, f.dolby);
      expect(track.isDolbyVisionProfile81, f.profile81);
      if (f.label != null) expect(track.hdrLabel, f.label);
      final inputTransfer = track.colorTransfer;
      final probe = PlaybackProbe({
        if (inputTransfer != null) 'video-params/gamma': inputTransfer,
      });
      expect(probe.renderTransfer, isNull);
    });
  }

  test('P7 levels get the Dolby recovery path without becoming P8.1', () {
    PlaybackPlan plan(Map<String, dynamic> fields) => PlaybackPlan(
          item: const JellyfinItem(id: 'one', name: 'Movie', type: 'Movie'),
          mediaSourceId: 'original',
          tracks: [MediaTrackInfo.fromJson({'Type': 'Video', ...fields})],
        );
    for (final level in [null, 6, 7]) {
      final profile7 = plan({
        'DvProfile': 7,
        'DvLevel': level,
        'DvBlSignalCompatibilityId': 6,
      });
      expect(profile7.isDolbyVisionProfile7, isTrue);
      expect(profile7.isDolbyVisionProfile81, isFalse);
      expect(profile7.needsDolbyVisionDecodeRecovery, isTrue);
    }
    expect(
      plan({'DvProfile': 8, 'DvBlSignalCompatibilityId': 1})
          .needsDolbyVisionDecodeRecovery,
      isTrue,
    );
    expect(
      plan({'DvProfile': 5, 'DvLevel': 6}).needsDolbyVisionDecodeRecovery,
      isFalse,
    );
    expect(plan({'VideoRangeType': 'HDR10'}).needsDolbyVisionDecodeRecovery,
        isFalse);
  });

  test('explicit P8 HLG compatibility overrides a generic HDR10 range', () {
    final track = MediaTrackInfo.fromJson({
      'Type': 'Video',
      'DvProfile': 8,
      'DvBlSignalCompatibilityId': 4,
      'VideoRangeType': 'DOVIWithHDR10',
    });
    expect(track.isDolbyVision, isTrue);
    expect(track.isDolbyVisionProfile81, isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_original_output.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

Map<String, Object?> _fixture(String range,
        {int? dv,
        int? compatibility,
        bool enhancement = false,
        String? transfer,
        String? name}) =>
    {
      'Type': 'Video',
      'Codec': 'hevc',
      'Profile': 'Main 10',
      'Width': 3840,
      'Height': 2160,
      'AverageFrameRate': 23.976,
      'BitDepth': 10,
      'VideoRangeType': range,
      'ColorPrimaries': 'bt2020',
      if (transfer != null) 'ColorTransfer': transfer,
      if (name != null) 'DisplayTitle': name,
      if (dv != null) ...{
        'DvProfile': dv,
        'DvLevel': 6,
        'BlPresentFlag': 1,
        'RpuPresentFlag': 1,
        'ElPresentFlag': enhancement ? 1 : 0,
        'DvBlSignalCompatibilityId': compatibility,
      },
    };

void main() {
  final paths = [
    (
      'HDR10+',
      _fixture('HDR10Plus'),
      {4},
      MobileHdrSourceKind.hdr10Plus,
      MobileHdrFormat.hdr10Plus,
      false
    ),
    (
      'HDR10+ static fallback',
      _fixture('HDR10Plus'),
      {2},
      MobileHdrSourceKind.hdr10Plus,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'HLG without optional transfer string',
      _fixture('HLG'),
      {3},
      MobileHdrSourceKind.hlg,
      MobileHdrFormat.hlg,
      false
    ),
    (
      'P7 MEL',
      _fixture('DOVIWithEL',
          dv: 7,
          compatibility: 6,
          enhancement: true,
          transfer: 'smpte2084',
          name: 'MEL'),
      {2},
      MobileHdrSourceKind.dv7,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'P7 FEL',
      _fixture('DOVIWithEL',
          dv: 7,
          compatibility: 6,
          enhancement: true,
          transfer: 'smpte2084',
          name: 'FEL'),
      {2},
      MobileHdrSourceKind.dv7,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'P8.1',
      _fixture('DOVIWithHDR10', dv: 8, compatibility: 1),
      {2},
      MobileHdrSourceKind.dv81,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'P8.4',
      _fixture('DOVIWithHLG', dv: 8, compatibility: 4),
      {3},
      MobileHdrSourceKind.dv84,
      MobileHdrFormat.hlg,
      true
    ),
  ];
  for (final (label, metadata, screen, kind, output, base) in paths) {

    test('$label uses the ordered candidates on the measured display', () async {
      final track = MediaTrackInfo.fromJson(metadata);
      final checked = <MobileHdrFormat>[];
      final selected = await media3OriginalOutput(track,
        displays: screen,
        convertSdr: false,
        software: false,
        supportsMedia3Software: (format) async => fail('hardware attempt'),
        supportsHardwareVideo: () async => fail('HDR attempt'),
        supportsHardwareHdr: (format) async {
          checked.add(format);
          return true;
        },
      );
      expect(checked, [output]);
      expect(selected?.hdr?.source, kind);
      expect(selected?.hdr?.output, output);
      expect(selected?.hdr?.baseLayer, base);
    });
  }

  test('P8.4 is never treated as PQ, nor is contradictory metadata trusted', () async {
    final metadata = _fixture('DOVIWithHLG', dv: 8, compatibility: 4);
    final selected = await media3OriginalOutput(MediaTrackInfo.fromJson(metadata),
      displays: {2},
      convertSdr: false,
      software: false,
      supportsMedia3Software: (format) async => false,
      supportsHardwareVideo: () async => false,
      supportsHardwareHdr: (format) async => true,
    );
    expect(selected, isNull);
    expect(hdrSourceKind(MediaTrackInfo.fromJson(
        {...metadata, 'ColorTransfer': 'smpte2084'})), isNull);
    expect(hdrSourceKind(MediaTrackInfo.fromJson(
        {...metadata, 'DvBlSignalCompatibilityId': 1})), isNull);
  });
}

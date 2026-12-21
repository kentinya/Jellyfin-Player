import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_device_video.dart';
import 'mobile_hdr_diagnostics.dart';

enum MobileHdrFormat {
  hdr10('hdr10', 'HDR10', 2),
  hdr10Plus('hdr10plus', 'HDR10+', 4),
  hlg('hlg', 'HLG', 3),
  sdrBase('sdr', 'SDR', 0),
  dolby4('dv4', '杜比视界 P4', 1),
  dolby5('dv5', '杜比视界 P5', 1),
  dolby7('dv7', '杜比视界 P7', 1),
  dolby8('dv8', '杜比视界 P8', 1),
  dolby10('dv10', '杜比视界 P10', 1);

  const MobileHdrFormat(this.wire, this.label, this.displayType);
  final String wire, label;
  final int displayType;
  int? get dolbyProfile => switch (this) {
        dolby4 => 4,
        dolby5 => 5,
        dolby7 => 7,
        dolby8 => 8,
        dolby10 => 10,
        _ => null,
      };
}

enum MobileHdrSourceKind {
  hdr10, hdr10Plus, hlg, dv4, dv5, dv7, dv81, dv82, dv84, dv100, dv101, dv104
}

int? mobileLocalDolbyProfile(MobileHdrSourceKind? source) => switch (source) {
  MobileHdrSourceKind.dv4 => 4,
  MobileHdrSourceKind.dv5 => 5,
  MobileHdrSourceKind.dv7 => 7,
  MobileHdrSourceKind.dv81 || MobileHdrSourceKind.dv82 ||
    MobileHdrSourceKind.dv84 => 8,
  MobileHdrSourceKind.dv100 || MobileHdrSourceKind.dv101 ||
    MobileHdrSourceKind.dv104 => 10,
  _ => null,
};

bool mobileAv1Dolby10(MobileHdrSourceKind? kind) => const {
  MobileHdrSourceKind.dv100, MobileHdrSourceKind.dv101, MobileHdrSourceKind.dv104,
}.contains(kind);

MobileHdrFormat? mobileAv1Dolby10Base(MobileHdrSourceKind? kind) => switch (kind) {
  MobileHdrSourceKind.dv101 => MobileHdrFormat.hdr10,
  MobileHdrSourceKind.dv104 => MobileHdrFormat.hlg,
  _ => null,
};

String? mobileHdrCodec(MediaTrackInfo track) =>
    isHevcTrack(track) ? 'hevc'
        : _normal(track.codec) == 'prores' ? 'prores'
        : extraVideoCodec(track);

class MobileHdrRoute {
  const MobileHdrRoute(this.source, this.output,
      {this.toneMapToSdr = false, this.media3Hdr10Base = false,
       this.localProcessed = false});
  final MobileHdrSourceKind source;
  final bool toneMapToSdr, media3Hdr10Base, localProcessed;

  /// A requested native path, not physical display readback.
  final MobileHdrFormat output;
  bool get usesMedia3 =>
      !toneMapToSdr && (output.dolbyProfile != null || media3Hdr10Base ||
          (baseLayer && output == MobileHdrFormat.hdr10Plus));
  bool get baseLayer =>
      !localProcessed && output.dolbyProfile == null &&
      (source == MobileHdrSourceKind.dv7 ||
          source == MobileHdrSourceKind.dv81 ||
          source == MobileHdrSourceKind.dv82 ||
          source == MobileHdrSourceKind.dv84 ||
          mobileAv1Dolby10Base(source) != null ||
          (source == MobileHdrSourceKind.hdr10Plus &&
              output == MobileHdrFormat.hdr10));
  String get label => localProcessed
      ? '本机 GPU 处理 → ${output.label}'
      : toneMapToSdr
      ? '${output.label}${baseLayer ? '兼容底层' : '原片'} → 本机 SDR 色调映射'
      : baseLayer
          ? '${output.label} 兼容底层（不含增强信息）'
          : '${output.label} 原片路径';
}

abstract interface class MobileHdrFormatCapabilities {
  Future<Set<int>> displayTypes();
  Future<bool> supports(MobileHdrFormat format, MediaTrackInfo track);
}

class AndroidHdrFormatCapabilities implements MobileHdrFormatCapabilities {
  const AndroidHdrFormatCapabilities();
  static const _channel =
      MethodChannel('app.jellyfincinema/android_video_capabilities');

  @override
  Future<Set<int>> displayTypes() async =>
      (await AndroidHdrDisplayCapabilities.read())?.types.toSet() ?? const {};

  @override
  Future<bool> supports(MobileHdrFormat format, MediaTrackInfo track,
      {bool software = false}) async {
    if (hdrSourceKind(track) == null) return false;
    try {
      return await _channel.invokeMethod<bool>('supportsHdrFormat', {
            'profile': format.wire,
            'software': software,
            'codec': mobileHdrCodec(track),
            'bitDepth': track.bitDepth,
            'width': track.width,
            'height': track.height,
            'fps': track.frameRate,
            if ((track.bitRate ?? 0) > 0) 'bitrate': track.bitRate,
          }).timeout(const Duration(milliseconds: 900)) ==
          true;
    } catch (_) {
      return false;
    }
  }
}

String _normal(String? text) => (text ?? '').trim().toLowerCase();
bool _pq(String value) => const {'smpte2084', 'pq', 'st2084'}.contains(value);
bool _hlg(String value) => const {'arib-std-b67', 'hlg'}.contains(value);

MobileHdrSourceKind? hdrSourceKind(MediaTrackInfo track) {
  final codec = mobileHdrCodec(track);
  if (track.type != 'Video' ||
      !const {'hevc', 'av1', 'vp9', 'prores'}.contains(codec) ||
      (track.width ?? 0) <= 0 ||
      (track.height ?? 0) <= 0 ||
      track.frameRate == null ||
      !track.frameRate!.isFinite ||
      track.frameRate! <= 0) {
    return null;
  }
  final range = _normal(track.videoRangeType);
  final transfer = _normal(track.colorTransfer);
  final primaries = _normal(track.colorPrimaries);
  final bc = track.dvBlSignalCompatibilityId;
  if (track.isDolbyVision) {
    if (codec == 'av1' && track.dolbyVisionProfile == 10) {
      if (extraVideoMode(track) != 'av1-10' || !_hdr10Bit(track, primaries) ||
          track.blPresentFlag == 0 || track.rpuPresentFlag == 0 ||
          (track.elPresentFlag ?? 0) > 0) {
        return null;
      }
      if (range == 'doviwithhdr10plus' && bc == 1 && _pq(transfer)) {
        return MobileHdrSourceKind.dv101;
      }
      if ((bc == 1 && const {'dovi', 'doviwithhdr10'}.contains(range) ||
               bc == null && range == 'doviwithhdr10') &&
          (transfer.isEmpty || _pq(transfer))) {
        return MobileHdrSourceKind.dv101;
      }
      if ((bc == 4 && const {'dovi', 'doviwithhlg'}.contains(range) ||
               bc == null && range == 'doviwithhlg') &&
          (transfer.isEmpty || _hlg(transfer))) {
        return MobileHdrSourceKind.dv104;
      }
      if ((bc == 0 || bc == null) && range == 'dovi') {
        return MobileHdrSourceKind.dv100;
      }
      return null;
    }
    if (codec != 'hevc' || track.blPresentFlag == 0) return null;
    if (track.dolbyVisionProfile == 4) {
      if (track.rpuPresentFlag == 0 || track.elPresentFlag == 0) return null;
      return MobileHdrSourceKind.dv4;
    }
    if (track.dolbyVisionProfile == 5) {
      if ((bc != null && bc != 0) ||
          track.rpuPresentFlag == 0 ||
          (track.elPresentFlag ?? 0) > 0) {
        return null;
      }
      return MobileHdrSourceKind.dv5;
    }
    // ID 2 explicitly signals an SDR-compatible base, not HDR10 or HLG.
    if (track.dolbyVisionProfile == 8 &&
        (bc == 2 || bc == null) &&
        range == 'doviwithsdr' &&
        const {8, 10}.contains(track.bitDepth) &&
        (track.elPresentFlag ?? 0) <= 0 &&
        const {
          '',
          'bt709',
          'bt.709',
          'bt1886',
          'srgb',
          'smpte170m',
          'iec61966-2-1'
        }.contains(transfer)) {
      return MobileHdrSourceKind.dv82;
    }
    if (!_hdr10Bit(track, primaries)) return null;
    switch (track.dolbyVisionProfile) {
      case 7
          when bc == 6 &&
              const {'doviwithel', 'doviwithelhdr10plus'}.contains(range) &&
              (transfer.isEmpty || _pq(transfer)):
        return MobileHdrSourceKind.dv7;
      case 8
          // Jellyfin's typed DOVIWithHDR10 range explicitly declares the PQ
          // base. The raw compatibility ID can be absent in proxy responses;
          // never accept an explicit, conflicting ID or a missing base layer.
          when (bc == null || bc == 1) &&
              (const {'doviwithhdr10', 'doviwithhdr10plus'}.contains(range) ||
                  (range == 'dovi' && bc == 1 && track.blPresentFlag == 1)) &&
              (track.elPresentFlag ?? 0) <= 0 &&
              (transfer.isEmpty || _pq(transfer)):
        return MobileHdrSourceKind.dv81;
      case 8
          when (bc == 4 || bc == null) &&
              range == 'doviwithhlg' &&
              (transfer.isEmpty || _hlg(transfer)):
        return MobileHdrSourceKind.dv84;
    }
    return null;
  }

  if (!_hdr10Bit(track, primaries) ||
      (track.rpuPresentFlag ?? 0) > 0 ||
      (track.elPresentFlag ?? 0) > 0) {
    return null;
  }
  final main10 = switch (codec) {
    'hevc' => hevcProfile(track) == 'main 10',
    'av1' => extraVideoMode(track) == 'av1-10',
    'vp9' => extraVideoMode(track) == 'vp9-10',
    'prores' => range == 'hdr10' && _pq(transfer) &&
        const {'bt2020', 'bt.2020'}.contains(primaries),
    _ => false,
  };
  if (!main10) return null;
  if (range == 'hdr10' &&
      track.hdr10PlusPresentFlag != true &&
      (transfer.isEmpty || _pq(transfer))) {
    return MobileHdrSourceKind.hdr10;
  }
  if (const {'hdr10plus', 'hdr10+'}.contains(range) &&
      track.hdr10PlusPresentFlag != false &&
      (transfer.isEmpty || _pq(transfer))) {
    return MobileHdrSourceKind.hdr10Plus;
  }
  if (range == 'hlg' && (transfer.isEmpty || _hlg(transfer))) {
    return MobileHdrSourceKind.hlg;
  }
  return null;
}

bool _hdr10Bit(MediaTrackInfo track, String primaries) =>
    (track.bitDepth == 10 ||
        (track.bitDepth == null &&
            isHevcTrack(track) &&
            hevcProfile(track) == 'main 10')) &&
    (primaries.isEmpty || const {'bt2020', 'bt.2020'}.contains(primaries));

bool hasDolbyHdr10PlusBase(MediaTrackInfo track, MobileHdrSourceKind? kind) =>
    track.hdr10PlusPresentFlag != false &&
    switch (kind) {
      MobileHdrSourceKind.dv7 =>
        _normal(track.videoRangeType) == 'doviwithelhdr10plus',
      MobileHdrSourceKind.dv81 || MobileHdrSourceKind.dv101 =>
        _normal(track.videoRangeType) == 'doviwithhdr10plus',
      _ => false,
    };

List<MobileHdrFormat> hdrOutputOrder(MobileHdrSourceKind? kind,
        {String? codec, bool dolbyHdr10PlusBase = false}) =>
    switch (kind) {
      // VP9 dynamic metadata needs an out-of-band path not currently wired
      // through libmpv. Its static HDR10 base is still eligible.
      MobileHdrSourceKind.hdr10Plus when codec == 'vp9' => const [
          MobileHdrFormat.hdr10
        ],
      MobileHdrSourceKind.hdr10Plus => const [
          MobileHdrFormat.hdr10Plus,
          MobileHdrFormat.hdr10
        ],
      MobileHdrSourceKind.hlg => const [MobileHdrFormat.hlg],
      MobileHdrSourceKind.dv84 => const [
          MobileHdrFormat.dolby8,
          MobileHdrFormat.hlg
        ],
      MobileHdrSourceKind.hdr10 => const [MobileHdrFormat.hdr10],
      MobileHdrSourceKind.dv7 => [
          MobileHdrFormat.dolby7,
          if (dolbyHdr10PlusBase) MobileHdrFormat.hdr10Plus,
          MobileHdrFormat.hdr10
        ],
      MobileHdrSourceKind.dv81 => [
          MobileHdrFormat.dolby8,
          if (dolbyHdr10PlusBase) MobileHdrFormat.hdr10Plus,
          MobileHdrFormat.hdr10
        ],
      MobileHdrSourceKind.dv82 => const [
          MobileHdrFormat.dolby8,
          MobileHdrFormat.sdrBase
        ],
      MobileHdrSourceKind.dv4 => const [MobileHdrFormat.dolby4],
      MobileHdrSourceKind.dv5 => const [MobileHdrFormat.dolby5],
      MobileHdrSourceKind.dv100 => const [MobileHdrFormat.dolby10],
      MobileHdrSourceKind.dv101 => [
          MobileHdrFormat.dolby10,
          if (dolbyHdr10PlusBase) MobileHdrFormat.hdr10Plus,
          MobileHdrFormat.hdr10,
        ],
      MobileHdrSourceKind.dv104 => const [MobileHdrFormat.dolby10, MobileHdrFormat.hlg],
      _ => const [],
    };

/// The legacy Android GPU renderer can map a verified HDR10 or HLG base;
/// it cannot reconstruct a Dolby-only P5 picture or a P7 enhancement layer.
MobileHdrFormat? mobileSdrToneMapBase(MobileHdrSourceKind kind) =>
    switch (kind) {
      MobileHdrSourceKind.hdr10 ||
      MobileHdrSourceKind.hdr10Plus ||
      MobileHdrSourceKind.dv7 ||
      MobileHdrSourceKind.dv81 ||
      MobileHdrSourceKind.dv101 =>
        MobileHdrFormat.hdr10,
      MobileHdrSourceKind.hlg ||
      MobileHdrSourceKind.dv84 || MobileHdrSourceKind.dv104 =>
        MobileHdrFormat.hlg,
      _ => null,
    };

Set<String> jellyfinExtendedHdrRanges(
  Set<int> types, {
  bool allowNativeDolby = true,
  bool allowSdrBase = false,
}) =>
    {
      if (types.contains(2) || types.contains(4)) 'HDR10Plus',
      if (types.contains(2)) ...[
        'DOVIWithHDR10',
        'DOVIWithHDR10Plus',
        'DOVIWithEL',
        'DOVIWithELHDR10Plus',
      ],
      if (types.contains(3)) ...['HLG', 'DOVIWithHLG'],
      if (allowSdrBase || (allowNativeDolby && types.contains(1)))
        'DOVIWithSDR',
      if (allowNativeDolby && types.contains(1)) ...[
        'DOVI',
        'DOVIWithEL',
        'DOVIWithELHDR10Plus',
        'DOVIWithHDR10',
        'DOVIWithHDR10Plus',
        'DOVIWithHLG',
      ],
    };

Set<String> extraCodecHdrRanges(Set<int> types, {required String codec}) => {
      if (types.contains(2)) 'HDR10',
      if (types.contains(2) || (codec == 'av1' && types.contains(4)))
        'HDR10Plus',
      if (types.contains(3)) 'HLG',
    };


/// Local P5 has to use the copy backend even with picture filters disabled.
bool mobileVidzerUsesDirectDecode(MobileHdrSourceKind? source,
    {required bool requested}) =>
    requested && source != MobileHdrSourceKind.dv5;

/// HDR processing follows the active display, not the source's Dolby badge.
List<String> mobileProcessedDisplayModes(
  MobileHdrSourceKind? source, bool hdr, Set<int> displays,
) {
  if (!hdr || source == MobileHdrSourceKind.dv82) return const ['sdr'];
  final hlgSource = source == MobileHdrSourceKind.hlg ||
      source == MobileHdrSourceKind.dv84 || source == MobileHdrSourceKind.dv104;
  final candidates = [
    if (hlgSource && displays.contains(3)) 'hlg',
    if (displays.contains(2)) 'pq',
    if (!hlgSource && displays.contains(3)) 'hlg',
    // Retain RPU conversion if this device cannot create an HDR window.
    if (mobileLocalDolbyProfile(source) != null) 'sdr',
  ];
  return candidates.isEmpty ? const ['sdr'] : candidates;
}

import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_dolby_compatibility.dart';
import 'mobile_hdr_format.dart';

typedef MobileOriginalOutput = ({
  MobileHdrRoute? hdr,
  bool software,
  bool sdrToHdr,
});

bool _requestsSdrToHdr(bool convertSdr, Set<int> displays) =>
    convertSdr && displays.contains(MobileHdrFormat.hdr10.displayType);

Future<MobileOriginalOutput?> media3OriginalOutput(
  MediaTrackInfo video, {
  required Set<int> displays,
  required bool convertSdr,
  required bool software,
  required Future<bool> Function(MobileHdrFormat? output)
      supportsMedia3Software,
  required Future<bool> Function() supportsHardwareVideo,
  required Future<bool> Function(MobileHdrFormat) supportsHardwareHdr,
}) async {
  final kind = hdrSourceKind(video);
  if (kind == null) {
    if (video.isHdr || video.isDolbyVision) return null;
    // SDR-to-PQ belongs to gpu-next. Skip Media3 before probing its decoders.
    if (_requestsSdrToHdr(convertSdr, displays)) return null;
    final supported = software
        ? await supportsMedia3Software(null)
        : await supportsHardwareVideo();
    if (!supported) return null;
    return (hdr: null, software: software, sdrToHdr: false);
  }
  final candidates = hdrOutputOrder(kind,
          codec: mobileHdrCodec(video),
          dolbyHdr10PlusBase: hasDolbyHdr10PlusBase(video, kind))
      .where((output) =>
          output == MobileHdrFormat.sdrBase ||
          displays.contains(output.displayType));
  for (final output in candidates) {
    final supported = software
        ? await supportsMedia3Software(output)
        : await supportsHardwareHdr(output);
    if (supported) {
      return (
        hdr: MobileHdrRoute(kind, output,
            media3Hdr10Base: output == MobileHdrFormat.hdr10 &&
                mobileHdrCodec(video) == 'hevc' &&
                mobileDolbyCompatibleBase(kind) == output),
        software: software,
        sdrToHdr: false
      );
    }
  }
  // Media3 has no configured HDR-to-SDR processor. The same original can
  // still be opened on libmpv, which can map a compatible layer locally.
  return null;
}

MobileOriginalOutput? mpvOriginalOutput(
  MediaTrackInfo video, {
  required Set<int> displays,
  required bool convertSdr,
  required bool software,
}) {
  final kind = hdrSourceKind(video);
  if (kind == null) {
    if (video.isHdr || video.isDolbyVision) return null;
    return (
      hdr: null,
      software: software,
      sdrToHdr: _requestsSdrToHdr(convertSdr, displays)
    );
  }
  if (mobileLocalDolbyProfile(kind) != null) {
    final output = switch (mobileLocalDolbyDisplayModes(kind, displays).first) {
      'pq' => MobileHdrFormat.hdr10,
      'hlg' => MobileHdrFormat.hlg,
      _ => MobileHdrFormat.sdrBase,
    };
    return (
      hdr: MobileHdrRoute(kind, output, localProcessed: true),
      software: software,
      sdrToHdr: false
    );
  }
  final base = mobileDolbyCompatibleBase(kind) ?? mobileSdrToneMapBase(kind);
  if (base == null) return null;
  final output =
      base == MobileHdrFormat.sdrBase || displays.contains(base.displayType)
          ? base
          : MobileHdrFormat.sdrBase;
  return (
    hdr: MobileHdrRoute(kind, output,
        localProcessed: true, toneMapToSdr: base != output),
    software: software,
    sdrToHdr: false
  );
}

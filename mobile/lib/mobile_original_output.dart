import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_dolby_compatibility.dart';
import 'mobile_hdr_format.dart';

typedef MobileOriginalOutput = ({
  MobileHdrRoute? hdr,
  bool software,
  bool sdrToHdr,
});

Future<MobileOriginalOutput?> media3OriginalOutput(
  MediaTrackInfo video, {
  required Set<int> displays,
  required bool convertSdr,
  required bool preferSoftware,
  required Future<bool> Function() supportsSystemSoftware,
  required Future<bool> Function() supportsHardwareVideo,
  required Future<bool> Function(MobileHdrFormat) supportsHardwareHdr,
  bool media3P7Base = true,
}) async {
  final kind = hdrSourceKind(video);
  if (kind == null) {
    if (video.isHdr || video.isDolbyVision) return null;
    final hardware = !preferSoftware && await supportsHardwareVideo();
    if (!hardware && !await supportsSystemSoftware()) return null;
    return (
      hdr: null,
      software: !hardware,
      sdrToHdr:
          convertSdr && displays.contains(MobileHdrFormat.hdr10.displayType)
    );
  }
  final candidates = hdrOutputOrder(kind,
          codec: mobileHdrCodec(video),
          dolbyHdr10PlusBase: hasDolbyHdr10PlusBase(video, kind))
      .where((output) =>
          (kind != MobileHdrSourceKind.dv7 ||
              media3P7Base ||
              output == MobileHdrFormat.dolby7) &&
          (output == MobileHdrFormat.sdrBase ||
              displays.contains(output.displayType)));
  if (!preferSoftware) {
    for (final output in candidates) {
      if (await supportsHardwareHdr(output)) {
        return (
          hdr: MobileHdrRoute(kind, output),
          software: false,
          sdrToHdr: false
        );
      }
    }
  }
  for (final output in candidates) {
    if (output == MobileHdrFormat.hdr10 ||
        output == MobileHdrFormat.hlg ||
        output == MobileHdrFormat.sdrBase) {
      if (!await supportsSystemSoftware()) return null;
      return (
        hdr: MobileHdrRoute(kind, output),
        software: true,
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
      sdrToHdr:
          convertSdr && displays.contains(MobileHdrFormat.hdr10.displayType)
    );
  }
  if (kind == MobileHdrSourceKind.dv5) {
    final output = displays.contains(MobileHdrFormat.hdr10.displayType)
        ? MobileHdrFormat.hdr10
        : displays.contains(MobileHdrFormat.hlg.displayType)
            ? MobileHdrFormat.hlg
            : MobileHdrFormat.sdrBase;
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

/// Only the initial Media3 attempt may hand over to a second engine.
Future<bool> startOriginalVideo({
  required bool pictureProcessing,
  required bool Function() current,
  required Future<bool> Function() tryMedia3,
  required Future<bool> Function({required bool retry}) tryMpv,
}) async {
  if (pictureProcessing) return current() && await tryMpv(retry: false);
  if (current() && await tryMedia3()) return true;
  return current() && await tryMpv(retry: true);
}

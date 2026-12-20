import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

import 'mobile_hdr_format.dart';
import 'mobile_source_policy.dart';

/// An explicit opt-in server audio conversion for the current video edition.
/// A target codec or permission to copy alone does not establish video copy.
Future<MobileVideoSource?> negotiateServerAudioFallback(
  JellyfinApi api,
  JellyfinItem item, {
  required PlaybackPlan original,
  Duration? resumeAt,
  MobileHdrRoute? route,
}) async {
  final sourceTrack = original.videoTrack;
  final codec = sourceTrack?.codec?.trim().toLowerCase();
  final edition = original.mediaSourceId;
  if (item.isAudio || original.item.id != item.id || edition.isEmpty ||
      !const {'h264', 'hevc'}.contains(codec) ||
      (original.isHdr &&
          (route == null || hdrSourceKind(sourceTrack!) != route.source))) {
    return null;
  }
  late final List<PlaybackPlan> offered;
  try {
    offered = await api.negotiateSources(
      item,
      mediaSourceId: edition,
      audioStreamIndex: original.activeServerAudioIndex,
      startAt: resumeAt,
      subtitleStreamIndex: -1,
      serverPathOnly: true,
      allowAudioStreamCopy: false,
      deviceProfile: androidSourceProfile(
        MobileSourceMode.originalPreferred,
        hevcProfiles: codec == 'hevc' ? const {'main', 'main 10'} : const {},
        preserveHevcForAudioFallback: codec == 'hevc',
        allowHdr10: route?.output == MobileHdrFormat.hdr10,
        extendedHdrRanges: route == null
            ? const <String>{}
            : jellyfinExtendedHdrRanges(
                {route.output.displayType},
                allowNativeDolby: route.output.dolbyProfile != null,
                allowSdrBase: route.output == MobileHdrFormat.sdrBase,
              ),
      ),
    );
  } on JellyfinNoPlaybackPath {
    return null;
  }

  final compatible = offered.where((plan) {
    final url = plan.transcodeUrl;
    final track = plan.videoTrack;
    return plan.mediaSourceId == edition &&
        track != null && track.codec?.trim().toLowerCase() == codec &&
        plan.isHdr == original.isHdr &&
        (!plan.isHdr || hdrSourceKind(track) == route?.source) &&
        url != null &&
        (plan.transcodeProtocol?.trim().toLowerCase() == 'hls' ||
            url.path.toLowerCase().endsWith('.m3u8')) &&
        plan.videoDelivery(serverPath: true) == VideoDelivery.audioTranscode &&
        _single(url, 'videocodec', 'copy') &&
        _single(url, 'allowvideostreamcopy', 'true') &&
        _single(url, 'audiocodec', 'aac') &&
        _single(url, 'allowaudiostreamcopy', 'false');
  }).toList(growable: false);
  if (compatible.isEmpty) return null;

  return selectMobileSource(
    compatible,
    mode: MobileSourceMode.originalPreferred,
    resumeAt: resumeAt,
    requireEncodedAudio: true,
    verifiedHdrVideoCopy: original.isHdr ? {edition} : const {},
    hdrRoutes: original.isHdr && route != null
        ? {edition: MobileHdrRoute(route.source, route.output,
            toneMapToSdr: route.toneMapToSdr)}
        : const {},
  );
}

bool _single(Uri url, String key, String value) {
  final matches = [
    for (final entry in url.queryParametersAll.entries)
      if (entry.key.toLowerCase() == key) ...entry.value,
  ];
  return matches.length == 1 && matches.single.trim().toLowerCase() == value;
}

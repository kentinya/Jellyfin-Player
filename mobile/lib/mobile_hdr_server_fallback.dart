import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_source_policy.dart';

/// One opt-in compatibility request for an already identified video edition.
/// This requests transcoding, but only the actual decoded output can prove
/// that Jellyfin returned SDR (with tone mapping when needed). The caller must check that before display.
Future<MobileVideoSource> negotiateServerSdr(
  JellyfinApi api,
  JellyfinItem item, {
  PlaybackPlan? original,
  String? expectedMediaSourceId,
  Duration? resumeAt,
}) async {
  if (original == null ||
      original.item.id != item.id ||
      original.videoTrack == null ||
      item.isAudio ||
      original.mediaSourceId.isEmpty ||
      (expectedMediaSourceId != null &&
          expectedMediaSourceId != original.mediaSourceId)) {
    throw const JellyfinApiException('未确认原片版本，不能请求服务器转码。');
  }
  final edition = original.mediaSourceId;
  final plans = await api.negotiateSources(
    item,
    forceVideoTranscode: true,
    allowAudioStreamCopy: false,
    mediaSourceId: edition,
    startAt: resumeAt,
    // This explicit subtitle choice also prevents an implicit second retry.
    subtitleStreamIndex: -1,
    deviceProfile: androidSourceProfile(MobileSourceMode.originalPreferred),
  );
  final compatible = plans
      .where((plan) {
        final url = plan.transcodeUrl;
        return plan.mediaSourceId == edition &&
            plan.videoTrack != null &&
            plan.isHdr == original.isHdr &&
            url != null &&
            (plan.transcodeProtocol?.toLowerCase() == 'hls' ||
                url.path.toLowerCase().endsWith('.m3u8')) &&
            _hasSingleValue(url, 'videocodec', 'h264') &&
            _hasSingleValue(url, 'audiocodec', 'aac') &&
            _hasSingleValue(url, 'allowvideostreamcopy', 'false') &&
            _hasSingleValue(url, 'allowaudiostreamcopy', 'false');
      })
      .toList(growable: false);
  if (compatible.isEmpty) {
    throw const JellyfinApiException('Jellyfin 没有返回同一版本的 H.264/AAC 视频转码流。');
  }
  return selectMobileSource(
    compatible,
    mode: MobileSourceMode.originalPreferred,
    resumeAt: resumeAt,
    unsupportedVideoSources: {edition},
    requireEncodedAudio: true,
  );
}

bool _hasSingleValue(Uri url, String key, String wanted) {
  final matches = [
    for (final entry in url.queryParametersAll.entries)
      if (entry.key.toLowerCase() == key) ...entry.value,
  ];
  return matches.length == 1 && matches.single.trim().toLowerCase() == wanted;
}

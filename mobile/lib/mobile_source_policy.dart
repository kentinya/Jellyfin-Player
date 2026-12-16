import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

import 'mobile_device_video.dart';

/// A choice for the next opening only. Never modifies Jellyfin configuration.
enum MobileSourceMode {
  originalOnly('强制原画', '仅播放服务器确认可以直放的原片'),
  originalPreferred('原画优先', '优先直放；没有直放版本时可使用服务器提供的兼容流'),
  smooth('流畅优先', '按 12 Mbps 协商，可使用服务器提供的兼容流');

  const MobileSourceMode(this.label, this.description);
  final String label, description;

  bool get directPlayOnly => this == originalOnly;
  int? get maxStreamingBitrate => this == smooth ? 12000000 : null;
}

/// The bundled player parses these containers and decodes AAC. HEVC is
/// added only for SDR profiles detected on this Android device.
Map<String, Object?> androidSourceProfile(
  MobileSourceMode mode, {
  Set<String> hevcProfiles = const {},
}) =>
    {
      'Name': 'Jellyfin Cinema Android · SDR',
      if (mode.maxStreamingBitrate case final cap?) ...{
        'MaxStreamingBitrate': cap,
        'MaxStaticBitrate': cap,
      },
      'DirectPlayProfiles': [
        {
          'Type': 'Video',
          'Container': 'mp4,m4v,mkv,mov',
          'VideoCodec': hevcProfiles.isEmpty ? 'h264' : 'h264,hevc',
          'AudioCodec': 'aac',
        },
      ],
      'CodecProfiles': [
        {
          'Type': 'Video',
          'Codec': 'h264',
          'Conditions': const [_sdrCondition],
        },
        if (hevcProfiles.isNotEmpty)
          {
            'Type': 'Video',
            'Codec': 'hevc',
            'Conditions': [
              _sdrCondition,
              {
                'Condition': 'EqualsAny',
                'Property': 'VideoProfile',
                'Value': hevcProfiles.join('|'),
                'IsRequired': true,
              },
            ],
          },
      ],
      'TranscodingProfiles': mode.directPlayOnly
          ? const <Object>[]
          : const [
              {
                'Type': 'Video',
                'Container': 'ts',
                'Protocol': 'hls',
                'VideoCodec': 'h264',
                'AudioCodec': 'aac',
                'MaxAudioChannels': '2',
                'Context': 'Streaming',
              },
            ],
      'SubtitleProfiles': const [
        {'Format': 'mov_text', 'Method': 'Embed'},
        {'Format': 'srt', 'Method': 'External'},
        {'Format': 'subrip', 'Method': 'External'},
        {'Format': 'vtt', 'Method': 'External'},
        {'Format': 'webvtt', 'Method': 'External'},
        {'Format': 'srt', 'Method': 'Embed'},
        {'Format': 'subrip', 'Method': 'Embed'},
        {'Format': 'ass', 'Method': 'Embed'},
        {'Format': 'ssa', 'Method': 'Embed'},
      ],
    };

const _sdrCondition = {
  'Condition': 'Equals',
  'Property': 'VideoRangeType',
  'Value': 'SDR',
};

class MobileVideoSource {
  const MobileVideoSource._({
    required this.plan,
    required this.url,
    required this.engineStart,
    required this.timelineOffset,
    required this.resume,
    required this.delivery,
    required this.reportMethod,
    required this.serverPath,
    required this.deliveryReasons,
    required this.sourceCount,
  });

  final PlaybackPlan plan;
  final Uri url;
  final Duration engineStart, timelineOffset, resume;
  final VideoDelivery delivery;
  final String reportMethod;
  final bool serverPath;
  final List<String> deliveryReasons;

  /// Number of candidates returned for this negotiation, not total files in the library.
  final int sourceCount;

  /// Chapters and source-specific server segment metadata are guarded by the
  /// caller's edition checks too. Never expose them on synthesized streams.
  bool get canUseOriginalTimelineFeatures =>
      delivery == VideoDelivery.directPlay;

  Duration reportPosition(Duration enginePosition) =>
      timelineOffset +
      (enginePosition < Duration.zero ? Duration.zero : enginePosition);
}

Future<MobileVideoSource> negotiateMobileSource(
  JellyfinApi api,
  JellyfinItem item, {
  MobileSourceMode mode = MobileSourceMode.originalOnly,
  MobileVideoCapabilities capabilities = const AndroidVideoCapabilities(),
}) async {
  final profiles = await capabilities.hevcProfiles();
  final plans = await api.negotiateSources(
    item,
    directPlayOnly: mode.directPlayOnly,
    maxStreamingBitrate: mode.maxStreamingBitrate,
    deviceProfile: androidSourceProfile(mode, hevcProfiles: profiles),
  );

  // A codec family in PlaybackInfo is not proof that the device can decode
  // this edition's profile, dimensions and frame rate.
  final unsupported = <String>{};
  for (final plan in plans) {
    for (final track in plan.tracks.where(isHevcTrack)) {
      if (!profiles.contains(hevcProfile(track)) ||
          !await capabilities.supportsHevc(track)) {
        unsupported.add(plan.mediaSourceId);
        break;
      }
    }
  }

  try {
    return selectMobileSource(
      plans,
      mode: mode,
      resumeAt: item.resumeAt,
      unsupportedVideoSources: unsupported,
    );
  } on JellyfinApiException {
    if (unsupported.isEmpty) rethrow;
    if (mode.directPlayOnly) {
      throw const JellyfinApiException(
        '强制原画：本机未确认支持该 HEVC 片源的规格。可换一个版本，或选择原画优先尝试兼容流。',
      );
    }
  }

  // Only when no candidate works and the user allows video transcoding.
  // Ask for H.264 instead of accepting an incompatible HEVC video copy.
  final fallback = await api.negotiateSources(
    item,
    forceVideoTranscode: true,
    maxStreamingBitrate: mode.maxStreamingBitrate,
    deviceProfile: androidSourceProfile(mode),
  );
  return selectMobileSource(
    fallback,
    mode: mode,
    resumeAt: item.resumeAt,
    unsupportedVideoSources: fallback.map((plan) => plan.mediaSourceId).toSet(),
  );
}

/// Prefer the highest-fidelity server-confirmed path across all editions.
/// A SupportsDirectStream flag paired with a static file URL isn't a real
/// remux URL; do not open it as if Jellyfin had already remuxed the media.
MobileVideoSource selectMobileSource(
  Iterable<PlaybackPlan> plans, {
  required MobileSourceMode mode,
  Duration? resumeAt,
  Set<String> unsupportedVideoSources = const {},
}) {
  MobileVideoSource? best;
  var bestRank = 99;
  final candidates = plans.toList(growable: false);
  for (final plan in candidates) {
    final requested = resumeAt ?? plan.item.resumeAt;
    final resume = requested < Duration.zero ? Duration.zero : requested;
    final cap = mode.maxStreamingBitrate;
    final bitrate = plan.bitrate;
    final canUseStatic =
        cap == null || (bitrate != null && bitrate > 0 && bitrate <= cap);
    final direct = plan.directUrl;
    final videoUnsupported =
        unsupportedVideoSources.contains(plan.mediaSourceId);
    if (!videoUnsupported &&
        canUseStatic &&
        plan.supportsDirectPlay &&
        direct != null &&
        !plan.isHdr) {
      return MobileVideoSource._(
        plan: plan,
        url: direct,
        engineStart: resume,
        timelineOffset: Duration.zero,
        resume: resume,
        delivery: VideoDelivery.directPlay,
        reportMethod: 'DirectPlay',
        serverPath: false,
        deliveryReasons: const [],
        sourceCount: candidates.length,
      );
    }

    final server = plan.transcodeUrl;
    if (mode.directPlayOnly || server == null) continue;
    final protocol = plan.transcodeProtocol?.trim().toLowerCase();
    final hls =
        protocol == 'hls' || server.path.toLowerCase().endsWith('.m3u8');
    final progressive = protocol == 'http' ||
        (protocol == null &&
            RegExp(
              r'\.(mp4|ts|mkv)$',
              caseSensitive: false,
            ).hasMatch(server.path));
    if (!hls && !progressive) continue;

    final delivery = plan.videoDelivery(serverPath: true);
    // Never knowingly copy HDR into the SDR Android profile. If Jellyfin
    // cannot confirm that this path re-encodes HDR, do not claim compatibility.
    if ((plan.isHdr || videoUnsupported) &&
        delivery != VideoDelivery.videoTranscode) {
      continue;
    }
    final rank = switch (delivery) {
      VideoDelivery.remux => 1,
      VideoDelivery.audioTranscode => 2,
      VideoDelivery.unknownTranscode => 3,
      VideoDelivery.videoTranscode => 4,
      _ => 5,
    };
    if (rank >= bestRank) continue;
    bestRank = rank;
    final serverStart = hls ? Duration.zero : resume;
    best = MobileVideoSource._(
      plan: plan,
      url: _withServerStart(server, serverStart),
      engineStart: hls ? resume : Duration.zero,
      timelineOffset: serverStart,
      resume: resume,
      delivery: delivery,
      // Jellyfin reporting identifies the session endpoint, while delivery
      // separately conveys whether the server owns a remux/encode.
      reportMethod: 'Transcode',
      serverPath: true,
      deliveryReasons: plan.serverDeliveryReasons,
      sourceCount: candidates.length,
    );
  }
  if (best != null) return best;
  throw JellyfinApiException(switch (mode) {
    MobileSourceMode.originalOnly => '强制原画：服务器没有返回可在安卓直放的 SDR 版本。',
    MobileSourceMode.originalPreferred => '服务器没有返回适合安卓的直放或兼容流，请检查片源及账号的转码权限。',
    MobileSourceMode.smooth => '服务器没有返回符合 12 Mbps 目标的安卓播放链接，可改用原画优先重试。',
  });
}

/// The Jellyfin HLS playlist uses the full media timeline. Progressive server
/// streams instead start at a server offset and the player timeline starts at 0.
Uri _withServerStart(Uri url, Duration start) {
  final params = <String, List<String>>{
    for (final entry in url.queryParametersAll.entries)
      if (entry.key.toLowerCase() != 'starttimeticks') entry.key: entry.value,
    if (start > Duration.zero)
      'StartTimeTicks': ['${JellyfinApi.durationTicks(start)}'],
  };
  return url.replace(queryParameters: params);
}

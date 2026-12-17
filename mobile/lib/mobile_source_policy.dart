import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

import 'mobile_device_audio.dart';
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

/// libmpv supplies the audio capabilities for this build. HEVC is
/// added only for SDR profiles detected on this Android device.
Map<String, Object?> androidSourceProfile(
  MobileSourceMode mode, {
  Set<String> hevcProfiles = const {},
  MobileAudioCapabilities audio = const MobileAudioCapabilities.baseline(),
  bool preserveHevcForAudioFallback = false,
}) =>
    {
      'Name': 'Jellyfin Cinema Android · SDR',
      if (mode.maxStreamingBitrate case final cap?) ...{
        'MaxStreamingBitrate': cap,
        'MaxStaticBitrate': cap,
      },
      'DirectPlayProfiles': [
        for (final container in ['mkv', 'mp4,m4v', 'mov'])
          {
            'Type': 'Video',
            'Container': container,
            'VideoCodec': hevcProfiles.isEmpty ? 'h264' : 'h264,hevc',
            'AudioCodec': audio.jellyfinCodecs(container),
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
          : [
              {
                'Type': 'Video',
                'Container': 'ts',
                'Protocol': 'hls',
                // Jellyfin may keep a compatible HEVC stream when only the
                // audio must change. This is permission, not proof of copy.
                'VideoCodec':
                    preserveHevcForAudioFallback && hevcProfiles.isNotEmpty
                        ? 'h264,hevc'
                        : 'h264',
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
  MobileAudioCapabilities audio = const MobileAudioCapabilities.baseline(),
}) async {
  final profiles = await capabilities.hevcProfiles();
  final plans = await api.negotiateSources(
    item,
    directPlayOnly: mode.directPlayOnly,
    maxStreamingBitrate: mode.maxStreamingBitrate,
    deviceProfile: androidSourceProfile(mode,
        hevcProfiles: profiles,
        audio: audio,
        preserveHevcForAudioFallback: false),
  );

  // A codec family in PlaybackInfo is not proof that the device can decode
  // this edition's profile, dimensions and frame rate.
  final unsupported = <String>{};
  final audioUnsupported = <String>{};
  for (final plan in plans) {
    if (audio.hasKnownIncompatibleAudio(plan)) {
      audioUnsupported.add(plan.mediaSourceId);
    }
    for (final track in plan.tracks.where(isHevcTrack)) {
      if (!profiles.contains(hevcProfile(track)) ||
          !await capabilities.supportsHevc(track)) {
        unsupported.add(plan.mediaSourceId);
        break;
      }
    }
  }

  MobileVideoSource? selected;
  JellyfinApiException? selectionError;
  try {
    selected = selectMobileSource(
      plans,
      mode: mode,
      resumeAt: item.resumeAt,
      unsupportedVideoSources: unsupported,
      unsupportedAudioSources: audioUnsupported,
    );
    if (selected.delivery == VideoDelivery.directPlay ||
        selected.delivery == VideoDelivery.remux ||
        selected.delivery == VideoDelivery.audioTranscode) {
      return selected;
    }
  } on JellyfinApiException catch (error) {
    selectionError = error;
    if (unsupported.isEmpty && audioUnsupported.isEmpty) rethrow;
    if (mode.directPlayOnly) {
      throw JellyfinApiException(unsupported.isNotEmpty
          ? '强制原画：本机未确认支持该 HEVC 片源的规格。可换一个版本，或选择原画优先尝试兼容流。'
          : '强制原画：本机不能解码该版本的音轨。可换一个版本，或选择原画优先尝试兼容流。');
    }
  }

  // Give Jellyfin one chance to encode only audio before accepting full
  // video transcoding. For HEVC allow preserving video only on a verified
  // SDR capability path; do not make HEVC a blanket transcode target.
  if (audioUnsupported.isNotEmpty) {
    final preserveHevc = unsupported.isEmpty &&
        plans.every((plan) => !plan.isHdr) &&
        plans.any((plan) => plan.tracks.any(isHevcTrack));
    try {
      final fallback = await api.negotiateSources(
        item,
        allowAudioStreamCopy: false,
        maxStreamingBitrate: mode.maxStreamingBitrate,
        deviceProfile: androidSourceProfile(mode,
            hevcProfiles: profiles,
            audio: audio,
            preserveHevcForAudioFallback: preserveHevc),
      );
      // Re-check fresh metadata if the server offered other editions.
      final rejectedVideo = {...unsupported};
      for (final plan in fallback) {
        for (final track in plan.tracks.where(isHevcTrack)) {
          if (!profiles.contains(hevcProfile(track)) ||
              !await capabilities.supportsHevc(track)) {
            rejectedVideo.add(plan.mediaSourceId);
            break;
          }
        }
      }
      final withEncodedAudio = selectMobileSource(
        fallback,
        mode: mode,
        resumeAt: item.resumeAt,
        unsupportedVideoSources: rejectedVideo,
        requireEncodedAudio: true,
      );
      if (withEncodedAudio.delivery != VideoDelivery.videoTranscode ||
          selected == null) {
        return withEncodedAudio;
      }
    } on JellyfinApiException {
      if (selected == null && unsupported.isEmpty) rethrow;
    }
  }
  if (selected != null) return selected;
  if (unsupported.isEmpty) throw selectionError!;

  // Only when no candidate works and the user allows video transcoding.
  final fallback = await api.negotiateSources(
    item,
    forceVideoTranscode: true,
    allowAudioStreamCopy: audioUnsupported.isEmpty,
    maxStreamingBitrate: mode.maxStreamingBitrate,
    deviceProfile: androidSourceProfile(mode, audio: audio),
  );
  return selectMobileSource(
    fallback,
    mode: mode,
    resumeAt: item.resumeAt,
    unsupportedVideoSources: fallback.map((plan) => plan.mediaSourceId).toSet(),
    requireEncodedAudio: audioUnsupported.isNotEmpty,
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
  Set<String> unsupportedAudioSources = const {},
  bool requireEncodedAudio = false,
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
    final audioUnsupported =
        unsupportedAudioSources.contains(plan.mediaSourceId);
    if (!requireEncodedAudio &&
        !audioUnsupported &&
        !videoUnsupported &&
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
    if ((audioUnsupported || requireEncodedAudio) &&
        !_hasExplicitAacEncode(server)) {
      continue;
    }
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

// Copy permission or a target codec alone isn't enough to know that audio
// really will be encoded. Reject ambiguous links rather than silently play
// known-incompatible audio. Live IsVideoDirect is a separate observation.
bool _hasExplicitAacEncode(Uri server) {
  String? value(String name) {
    final found = [
      for (final item in server.queryParametersAll.entries)
        if (item.key.toLowerCase() == name) ...item.value,
    ];
    return found.length == 1 ? found.single.trim().toLowerCase() : null;
  }

  return value('audiocodec') == 'aac' &&
      value('allowaudiostreamcopy') == 'false';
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

import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

import 'mobile_device_audio.dart';
import 'mobile_hdr10_trial.dart';
import 'mobile_hdr_format.dart';

const _androidSubtitleProfiles = [
  {'Format': 'mov_text', 'Method': 'Embed'},
  {'Format': 'srt', 'Method': 'External'},
  {'Format': 'subrip', 'Method': 'External'},
  {'Format': 'vtt', 'Method': 'External'},
  {'Format': 'webvtt', 'Method': 'External'},
  {'Format': 'srt', 'Method': 'Embed'},
  {'Format': 'subrip', 'Method': 'Embed'},
  {'Format': 'ass', 'Method': 'Embed'},
  {'Format': 'ssa', 'Method': 'Embed'},
  // The bundled libmpv decodes embedded PGS; the native HDR surface
  // already routes image subtitles to the Flutter texture renderer.
  {'Format': 'pgs', 'Method': 'Embed'},
  {'Format': 'pgssub', 'Method': 'Embed'},
  {'Format': 'hdmv_pgs_subtitle', 'Method': 'Embed'},
  {'Format': 'vobsub', 'Method': 'Embed'},
  {'Format': 'dvdsub', 'Method': 'Embed'},
  {'Format': 'dvd_subtitle', 'Method': 'Embed'},
  {'Format': 'dvbsub', 'Method': 'Embed'},
  {'Format': 'dvb_subtitle', 'Method': 'Embed'},
  {'Format': 'ttml', 'Method': 'Embed'},
  {'Format': 'text', 'Method': 'Embed'},
];

/// A request for the unchanged file, not a claim that a device can render it.
/// Jellyfin's empty direct-play fields accept all matching stream types.
const mobileOriginalProfile = <String, Object?>{
  'Name': 'Jellyfin Cinema Android · Original',
  'MaxStreamingBitrate': null,
  'MaxStaticBitrate': null,
  'DirectPlayProfiles': [
    {'Type': 'Video', 'Container': '', 'VideoCodec': '', 'AudioCodec': ''},
  ],
  'CodecProfiles': [],
  'TranscodingProfiles': [],
  'SubtitleProfiles': _androidSubtitleProfiles,
};

Map<String, Object?> androidHdr10TrialProfile(MobileAudioCapabilities audio) {
  return {
    ...mobileOriginalProfile,
    'Name': 'Jellyfin Cinema Android · HDR10 direct source trial',
    'DirectPlayProfiles': [
      for (final container in ['mkv', 'mp4,m4v', 'mov'])
        {
          'Type': 'Video',
          'Container': container,
          'VideoCodec': 'hevc',
          'AudioCodec': audio.jellyfinCodecs(container),
        },
    ],
    'CodecProfiles': const [
      {
        'Type': 'Video',
        'Codec': 'hevc',
        'Conditions': [
          {
            'Condition': 'Equals',
            'Property': 'VideoRangeType',
            'Value': 'HDR10',
            'IsRequired': true,
          },
          {
            'Condition': 'EqualsAny',
            'Property': 'VideoProfile',
            'Value': 'main 10|main10',
            'IsRequired': true,
          },
          {
            'Condition': 'Equals',
            'Property': 'VideoBitDepth',
            'Value': '10',
            'IsRequired': true,
          },
        ],
      },
    ],
  };
}

Future<MobileVideoSource> negotiateMobileHdr10Trial(
  JellyfinApi api,
  JellyfinItem item, {
  MobileHdr10Capabilities capabilities = const AndroidHdr10Capabilities(),
  MobileAudioCapabilities audio = const MobileAudioCapabilities.baseline(),
}) async {
  if (!await capabilities.displaySupportsHdr10()) {
    throw JellyfinApiException('HDR10 试播：当前屏幕未报告 HDR10 支持。');
  }
  final plans = await api.negotiateSources(
    item,
    directPlayOnly: true,
    startAt: Duration.zero,
    deviceProfile: androidHdr10TrialProfile(audio),
  );

  var hasHdr10 = false;
  var hasDirect = false;
  var audioRejected = false;
  for (final plan in plans) {
    final videos = plan.tracks.where((track) => track.type == 'Video').toList();
    if (videos.length != 1 || !isHdr10TrialTrack(videos.single)) continue;
    hasHdr10 = true;
    final direct = plan.directUrl;
    final container = plan.container?.split(',').first.trim().toLowerCase();
    if (!plan.supportsDirectPlay ||
        direct == null ||
        !const {'mkv', 'mp4', 'm4v', 'mov'}.contains(container)) {
      continue;
    }
    hasDirect = true;
    if (audio.hasKnownIncompatibleAudio(plan)) {
      audioRejected = true;
      continue;
    }
    if (!await capabilities.supportsHdr10Video(videos.single)) continue;
    // Query again only after server negotiation: a dock/display may have
    // changed while the request was in flight. Never cache this signal.
    if (!await capabilities.displaySupportsHdr10()) {
      throw JellyfinApiException('HDR10 试播：当前屏幕已变化，未确认 HDR10 支持。');
    }
    return MobileVideoSource._(
      plan: plan,
      url: direct,
      resume: Duration.zero,
      sourceCount: plans.length,
    );
  }
  throw JellyfinApiException(
    !hasHdr10
        ? 'HDR10 试播：没有可确认的 HEVC Main 10 静态 HDR10 版本。杜比视界、HDR10+ 和 HLG 不在本次试播范围。'
        : !hasDirect
            ? 'HDR10 试播：Jellyfin 没有提供可直接播放的原片，未请求转码。'
            : audioRejected
                ? 'HDR10 试播：没有可确认能直放且音轨兼容的版本，未请求转码。'
                : 'HDR10 试播：未确认本机硬解支持这段视频的尺寸、帧率或编码规格。',
  );
}

class MobileVideoSource {
  const MobileVideoSource._({
    required this.plan,
    required this.url,
    required this.resume,
    required this.sourceCount,
    this.hdrRoute,
  });

  final PlaybackPlan plan;
  final Uri url;
  final Duration resume;
  final int sourceCount;
  final MobileHdrRoute? hdrRoute;

  VideoDelivery get delivery => VideoDelivery.directPlay;
  String get reportMethod => 'DirectPlay';
  Duration get engineStart => resume;

  MobileVideoSource withHdrRoute(MobileHdrRoute? route) => MobileVideoSource._(
        plan: plan,
        url: url,
        resume: resume,
        sourceCount: sourceCount,
        hdrRoute: route,
      );

  Duration reportPosition(Duration enginePosition) =>
      enginePosition < Duration.zero ? Duration.zero : enginePosition;
}

const _noDirectAddress = JellyfinNoPlaybackPath('服务器未提供原片直连地址');

/// Lock the unchanged edition before selecting a player or an output format.
Future<MobileVideoSource> negotiateMobileOriginal(
  JellyfinApi api,
  JellyfinItem item, {
  String? mediaSourceId,
  Duration? resumeAt,
}) async {
  final List<PlaybackPlan> plans;
  try {
    plans = await api.negotiateSources(
      item,
      directPlayOnly: true,
      retryOriginalNegotiation: false,
      mediaSourceId: mediaSourceId,
      startAt: resumeAt,
      deviceProfile: mobileOriginalProfile,
    );
  } on JellyfinNoPlaybackPath {
    throw _noDirectAddress;
  }

  final direct =
      plans.where((plan) => plan.supportsDirectPlay && plan.directUrl != null);
  if (direct.isEmpty) throw _noDirectAddress;
  final videos = direct.where((plan) => plan.videoTrack != null);
  if (videos.isEmpty) throw const JellyfinApiException('原片未报告视频轨。');
  final plan = videos.first;
  final resume = resumeAt ?? plan.item.resumeAt;
  return MobileVideoSource._(
    plan: plan,
    url: plan.directUrl!,
    resume: resume < Duration.zero ? Duration.zero : resume,
    sourceCount: plans.map((entry) => entry.mediaSourceId).toSet().length,
  );
}

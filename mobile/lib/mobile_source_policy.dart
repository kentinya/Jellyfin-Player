import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

import 'mobile_device_audio.dart';
import 'mobile_lan_http.dart';
import 'mobile_device_video.dart';
import 'mobile_hdr10_trial.dart';
import 'mobile_hdr_format.dart';
import 'mobile_software_video.dart';

/// A choice for the next opening only. Never modifies Jellyfin configuration.
enum MobileSourceMode {
  originalOnly('强制原画', '只直放兼容原片，不让服务器转换'),
  originalPreferred('原画优先', '优先直放；没有直放版本时可使用服务器提供的兼容流'),
  smooth('流畅优先', '按 12 Mbps 协商，可使用服务器提供的兼容流');

  const MobileSourceMode(this.label, this.description);
  final String label, description;

  bool get directPlayOnly => this == originalOnly;
  int? get maxStreamingBitrate => this == smooth ? 12000000 : null;
}

/// Advertise only detected capabilities. Admission of each HDR10 file also
/// checks its exact decoder requirements after Jellyfin's response.
Map<String, Object?> androidSourceProfile(
  MobileSourceMode mode, {
  Set<String> hevcProfiles = const {},
  Set<String> extraVideoModes = const {},
  MobileAudioCapabilities audio = const MobileAudioCapabilities.baseline(),
  bool preserveHevcForAudioFallback = false,
  bool allowAllOriginalTracks = false,
  bool allowHdr10 = false,
  Set<String> extendedHdrRanges = const {},
  Set<String> av1HdrRanges = const {},
  bool allowAv1HighSoftware = false,
  Set<String> vp9HdrRanges = const {},
  Set<String> legacyCodecs = const {},
}) =>
    {
      'Name': allowHdr10 ||
              extendedHdrRanges.isNotEmpty ||
              av1HdrRanges.isNotEmpty ||
              vp9HdrRanges.isNotEmpty
          ? 'Jellyfin Cinema Android · HDR10'
          : 'Jellyfin Cinema Android · SDR',
      // Jellyfin defaults both omitted fields to 8 Mbps, which can turn
      // an otherwise compatible 4K original into an unnecessary transcode.
      // Match the desktop profile for originals; keep the smooth preset
      // and Jellyfin's own per-user/remote limits intact.
      'MaxStreamingBitrate': mode.maxStreamingBitrate ?? 200000000,
      'MaxStaticBitrate': mode.maxStreamingBitrate ?? 200000000,
      'DirectPlayProfiles': [
        if (allowAllOriginalTracks)
          {
            'Type': 'Video',
            // Jellyfin treats empty profile fields as unconstrained, not '*'.
            'Container': '',
            'AudioCodec': '',
            'VideoCodec': [
              'h264',
              if (hevcProfiles.isNotEmpty) 'hevc',
              if (extraVideoModes.contains('vp8')) 'vp8',
              if (_vp9Modes(extraVideoModes).isNotEmpty) 'vp9',
              if (_av1Modes(extraVideoModes).isNotEmpty) 'av1',
              ...legacyCodecs,
            ].join(','),
          }
        else ...[
        for (final container in ['mkv', 'mp4,m4v', 'mov'])
          {
            'Type': 'Video',
            'Container': container,
            'VideoCodec': [
              'h264',
              if (hevcProfiles.isNotEmpty) 'hevc',
              if (container == 'mkv') ...legacyCodecs,
              if (container == 'mp4,m4v' && legacyCodecs.contains('mpeg4'))
                'mpeg4',
              if (container == 'mkv' && extraVideoModes.contains('vp8')) 'vp8',
              if (container == 'mkv' && _vp9Modes(extraVideoModes).isNotEmpty)
                'vp9',
              if (container != 'mov' && _av1Modes(extraVideoModes).isNotEmpty)
                'av1',
            ].join(','),
            'AudioCodec': audio.jellyfinCodecs(container),
          },
        if (extraVideoModes.isNotEmpty &&
            audio.codecs.any((codec) => codec == 'opus' || codec == 'vorbis'))
          {
            'Type': 'Video',
            'Container': 'webm',
            'VideoCodec': [
              if (extraVideoModes.contains('vp8')) 'vp8',
              if (_vp9Modes(extraVideoModes).isNotEmpty) 'vp9',
              if (_av1Modes(extraVideoModes).isNotEmpty) 'av1',
            ].join(','),
            'AudioCodec': audio.codecs
                .where((codec) => codec == 'opus' || codec == 'vorbis')
                .join(','),
          },
        ],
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
              if (allowHdr10 || extendedHdrRanges.isNotEmpty)
                {
                  'Condition': 'EqualsAny',
                  'Property': 'VideoRangeType',
                  'Value': [
                    'SDR',
                    if (allowHdr10) 'HDR10',
                    ...extendedHdrRanges,
                  ].join('|'),
                  'IsRequired': true,
                }
              else
                _sdrCondition,
              {
                'Condition': 'EqualsAny',
                'Property': 'VideoProfile',
                'Value': [
                  ...hevcProfiles,
                  if (hevcProfiles.contains('main 10')) 'main10',
                ].join('|'),
                'IsRequired': true,
              },
            ],
          },
        if (extraVideoModes.contains('vp8'))
          {
            'Type': 'Video',
            'Codec': 'vp8',
            'Conditions': const [_sdrCondition],
          },
        if (_vp9Modes(extraVideoModes).isNotEmpty)
          {
            'Type': 'Video',
            'Codec': 'vp9',
            'Conditions': [
              _rangeCondition(vp9HdrRanges),
              {
                'Condition': 'EqualsAny',
                'Property': 'VideoProfile',
                'Value': _vp9Modes(extraVideoModes).join('|'),
                'IsRequired': true,
              },
            ],
          },
        for (final codec in legacyCodecs)
          {
            'Type': 'Video',
            'Codec': codec,
            'Conditions': const [_sdrCondition],
          },
        if (_av1Modes(extraVideoModes).isNotEmpty)
          {
            'Type': 'Video',
            'Codec': 'av1',
            'Conditions': [
              _rangeCondition(av1HdrRanges),
              {
                'Condition': allowAv1HighSoftware ? 'EqualsAny' : 'Equals',
                'Property': 'VideoProfile',
                'Value': allowAv1HighSoftware ? 'main|high' : 'main',
                'IsRequired': true,
              },
              {
                'Condition': _av1Modes(extraVideoModes).length == 1
                    ? 'Equals'
                    : 'LessThanEqual',
                'Property': 'VideoBitDepth',
                'Value': _av1Modes(extraVideoModes).last,
                // With a local AV1 software decoder, absent metadata should
                // not veto the original before either engine can read it.
                // Jellyfin still checks any numeric depth it does report.
                'IsRequired': !allowAv1HighSoftware,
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
      'SubtitleProfiles': _androidSubtitleProfiles,
    };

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
const _fixedAndroidOriginalProfile = <String, Object?>{
  'Name': 'Jellyfin Cinema Android · Original',
  'MaxStreamingBitrate': 200000000,
  'MaxStaticBitrate': 200000000,
  'DirectPlayProfiles': [
    {'Type': 'Video', 'Container': '', 'VideoCodec': '', 'AudioCodec': ''},
    {'Type': 'Audio', 'Container': '', 'AudioCodec': ''},
  ],
  'CodecProfiles': [],
  'TranscodingProfiles': [],
  'SubtitleProfiles': _androidSubtitleProfiles,
};

List<String> _vp9Modes(Set<String> modes) => [
      if (modes.contains('vp9-8')) ...['profile 0', '0'],
      if (modes.contains('vp9-10')) ...['profile 2', '2'],
    ];

List<String> _av1Modes(Set<String> modes) => [
      if (modes.contains('av1-8')) '8',
      if (modes.contains('av1-10')) '10',
    ];

Map<String, Object> _rangeCondition(Set<String> extra) => extra.isEmpty
    ? _sdrCondition
    : {
        'Condition': 'EqualsAny',
        'Property': 'VideoRangeType',
        'Value': ['SDR', ...extra].join('|'),
        'IsRequired': true,
      };

const _sdrCondition = {
  'Condition': 'Equals',
  'Property': 'VideoRangeType',
  'Value': 'SDR',
};

Map<String, Object?> androidHdr10TrialProfile(MobileAudioCapabilities audio) {
  final base = androidSourceProfile(
    MobileSourceMode.originalOnly,
    audio: audio,
  );
  return {
    ...base,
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
      engineStart: Duration.zero,
      timelineOffset: Duration.zero,
      resume: Duration.zero,
      delivery: VideoDelivery.directPlay,
      reportMethod: 'DirectPlay',
      serverPath: false,
      deliveryReasons: const [],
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

bool mobileAv1HighSdr(MediaTrackInfo? track) =>
    track != null &&
    MobileSoftwareVideo.codec(track) == 'av1' &&
    track.profile?.trim().toLowerCase() == 'high' &&
    !track.isHdr;

class MobileVideoSource {
  /// An original with a known audio track and no video needs no video renderer.
  bool get audioOnly =>
      delivery == VideoDelivery.directPlay &&
      plan.videoTrack == null &&
      plan.tracks.any((track) => track.type == 'Audio');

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
    this.hdrRoute,
    this.softwareDecode = false,
  });

  final PlaybackPlan plan;
  final Uri url;
  final Duration engineStart, timelineOffset, resume;
  final VideoDelivery delivery;
  final String reportMethod;
  final bool serverPath;
  final List<String> deliveryReasons;
  final MobileHdrRoute? hdrRoute;
  final bool softwareDecode;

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

class MobileOriginalUnsupported extends JellyfinApiException {
  const MobileOriginalUnsupported(super.message);
}

class MobileAudioOriginalUnsupported extends JellyfinApiException {
  const MobileAudioOriginalUnsupported(super.message);
}

Future<MobileVideoSource> negotiateMobileSource(
  JellyfinApi api,
  JellyfinItem item, {
  MobileSourceMode mode = MobileSourceMode.originalOnly,
  MobileHdr10Capabilities hdr10 = const AndroidHdr10Capabilities(),
  MobileHdrFormatCapabilities extendedHdr =
      const AndroidHdrFormatCapabilities(),
  bool allowNativeDolby = true,
  bool processWithMpv = false,
  bool allowMpvP5 = false,
  bool allowMedia3TrueHd = false,
  bool allowLocalHdrToneMap = false,
  bool sdrCompatibilityOnly = false,
  bool manualSoftware = false,
  bool media3Software = false,
  bool allowAv1HighSoftware = false,
  bool allowAllOriginalTracks = false,
  bool useFixedOriginalProfile = false,
  String? mediaSourceId,
  int? audioStreamIndex,
  Duration? resumeAt,
  void Function(List<PlaybackPlan>)? onSourceMetadata,
  MobileSoftwareVideo software = const MobileSoftwareVideo.disabled(),
  MobileVideoCapabilities capabilities = const AndroidVideoCapabilities(),
  MobileExtraVideoCapabilities extraVideo =
      const AndroidExtraVideoCapabilities(),
  MobileAudioCapabilities audio = const MobileAudioCapabilities.baseline(),
}) async {
  final fixedOriginal =
      mode.directPlayOnly && (useFixedOriginalProfile || allowAllOriginalTracks);
  // Request the original before consulting display, codec or decoder choices.
  // Existing per-source capability checks below still decide how to play it.
  final fixedPlans = fixedOriginal
      ? await api.negotiateSources(
          item,
          directPlayOnly: true,
          preferLocalSubtitles: true,
          mediaSourceId: mediaSourceId,
          audioStreamIndex: audioStreamIndex,
          startAt: resumeAt,
          onSourceMetadata: onSourceMetadata,
          deviceProfile: _fixedAndroidOriginalProfile,
        )
      : null;
  final videoCaps = await (
    capabilities.hevcProfiles(),
    extraVideo.modes(),
  ).wait;
  final (profiles, extraModes) = videoCaps;
  final local = mode == MobileSourceMode.smooth
      ? const MobileSoftwareVideo.disabled()
      : software;
  final softwareSources = <String>{};
  // Do not change the low-bandwidth preset. An HDR bitstream requiring
  // conversion stays on the established compatibility profile.
  final canProbeHevc = !sdrCompatibilityOnly &&
      mode != MobileSourceMode.smooth &&
      (profiles.isNotEmpty ||
          (manualSoftware && local.codecs.contains('hevc')));
  final canProbeHdr10 = canProbeHevc &&
      (profiles.contains('main 10') ||
          (manualSoftware && local.codecs.contains('hevc')));
  final canProbeAv1 = !sdrCompatibilityOnly &&
      mode != MobileSourceMode.smooth &&
      ((manualSoftware && local.codecs.contains('av1')) ||
          extraModes.any(
            (value) => const {
              'av1-10',
              'av1-hdr10',
              'av1-hdr10plus',
              'av1-hlg',
            }.contains(value),
          ));
  // Native P10 can be available even if the device exposes no plain AV1 decoder.
  final canProbeP10 = !sdrCompatibilityOnly && mode != MobileSourceMode.smooth;
  final canProbeVp9 = !sdrCompatibilityOnly &&
      mode != MobileSourceMode.smooth &&
      ((manualSoftware && local.codecs.contains('vp9')) ||
          extraModes.any(
            (value) => const {'vp9-10', 'vp9-hdr10', 'vp9-hlg'}.contains(value),
          ));
  final (advertiseHdr10, displays) = await (
    canProbeHdr10 ? hdr10.displaySupportsHdr10() : Future.value(false),
    canProbeHevc || canProbeAv1 || canProbeVp9 || canProbeP10
        ? extendedHdr.displayTypes()
        : Future.value(const <int>{}),
  ).wait;
  final localToneMap = allowLocalHdrToneMap &&
      !sdrCompatibilityOnly &&
      mode != MobileSourceMode.smooth;
  final advertisedTypes = {
    ...displays,
    // These are eligible HDR inputs, not claims about the screen. Each
    // concrete original still needs an exact decoder check before selection.
    if (localToneMap) ...{2, 3},
  };
  final av1HdrRanges = canProbeAv1
      ? extraCodecHdrRanges(advertisedTypes, codec: 'av1')
      : const <String>{};
  final vp9HdrRanges = canProbeVp9
      ? extraCodecHdrRanges(advertisedTypes, codec: 'vp9')
      : const <String>{};

  final hdrRoutes = <String, MobileHdrRoute>{};
  final pathsForLocalToneMap =
      <String, (MobileHdrSourceKind, MediaTrackInfo, String?)>{};
  Future<bool> unsupportedVideo(
    PlaybackPlan plan, {
    bool rememberSoftware = false,
  }) async {
    if (plan.isHdr) return !hdrRoutes.containsKey(plan.mediaSourceId);
    final videos = plan.tracks.where((track) => track.type == 'Video').toList();
    for (final track in videos) {
      final name = MobileSoftwareVideo.codec(track);
      if (mobileAv1HighSdr(track) && allowAllOriginalTracks) {
        if (!allowAv1HighSoftware || videos.length != 1) return true;
        if (rememberSoftware) softwareSources.add(plan.mediaSourceId);
        continue;
      }
      if (manualSoftware) {
        if (!local.acceptsManual(track)) return true;
        if (rememberSoftware) softwareSources.add(plan.mediaSourceId);
        continue;
      }
      final container = plan.container?.split(',').first.trim().toLowerCase();
      bool hasHardware = true;
      if (isHevcTrack(track)) {
        hasHardware = profiles.contains(hevcProfile(track)) &&
            await capabilities.supportsHevc(track);
      }
      final codec = extraVideoCodec(track);
      if (codec != null && !const {'mpeg2video', 'mpeg4'}.contains(codec)) {
        final supportedContainer = container == null ||
            container.isEmpty ||
            container == 'mkv' ||
            container == 'webm' ||
            (codec == 'av1' && (container == 'mp4' || container == 'm4v'));
        if (!allowAllOriginalTracks && !supportedContainer) return true;
        hasHardware = extraModes.contains(extraVideoMode(track)) &&
            await extraVideo.supports(track);
      }
      if (const {'mpeg2video', 'mpeg4'}.contains(name)) {
        final legacyContainer = container == 'mkv' ||
            (name == 'mpeg4' && const {'mp4', 'm4v'}.contains(container));
        if (!allowAllOriginalTracks && !legacyContainer) return true;
        hasHardware = extraModes.contains(extraVideoMode(track)) &&
            await extraVideo.supports(track);
      }
      // High 10 AVC isn't the ordinary 8-bit Android hardware baseline.
      final high10 = name == 'h264' && (track.bitDepth ?? 8) == 10;
      if (high10 && local.allows(track)) hasHardware = false;
      if (hasHardware) continue;
      if (videos.length != 1 || !local.allows(track)) return true;
      if (rememberSoftware) softwareSources.add(plan.mediaSourceId);
    }
    return false;
  }

  final media3TrueHd = allowMedia3TrueHd &&
      canProbeHdr10 &&
      displays.contains(MobileHdrFormat.hdr10.displayType);
  final advertisedAudio = media3TrueHd
      ? MobileAudioCapabilities.fromDecoders(
          {...audio.codecs, 'truehd'}, media3: audio.media3)
      : audio;

  Map<String, Object?> originalProfile({
    bool scopedDolby81 = false,
    String? scopedAv1Range,
  }) =>
      androidSourceProfile(
        mode,
        hevcProfiles: {...profiles, ...local.hevcProfiles},
        extraVideoModes: {
          ...extraModes,
          ...local.extraModes,
          if (scopedAv1Range != null) ...['av1-8', 'av1-10'],
          if (av1HdrRanges.isNotEmpty || allowAv1HighSoftware) 'av1-10',
          if (allowAv1HighSoftware) 'av1-8',
          if (vp9HdrRanges.isNotEmpty) 'vp9-10',
        },
        audio: advertisedAudio,
        allowAllOriginalTracks: allowAllOriginalTracks && mode.directPlayOnly,
        legacyCodecs: {
          ...local.legacy,
          ...extraModes.intersection(const {'mpeg2video', 'mpeg4'}),
        },
        allowHdr10: advertiseHdr10 || (localToneMap && canProbeHdr10),
        extendedHdrRanges: {
          if (canProbeHevc)
            ...jellyfinExtendedHdrRanges(
              advertisedTypes,
              allowNativeDolby: allowNativeDolby,
              allowSdrBase: true,
            ),
          if (scopedDolby81) 'DOVI',
        },
        av1HdrRanges: {
          ...av1HdrRanges,
          if (scopedAv1Range != null) scopedAv1Range,
        },
        allowAv1HighSoftware: allowAv1HighSoftware,
        vp9HdrRanges: vp9HdrRanges,
      );

  bool localP10Software(MediaTrackInfo track) =>
      manualSoftware && allowAv1HighSoftware && local.acceptsManual(track);

  Future<bool> canUseP10(MediaTrackInfo video, MobileHdrSourceKind kind) async {
    if (!processWithMpv && !manualSoftware && allowNativeDolby &&
        displays.contains(1) &&
        await extendedHdr.supports(MobileHdrFormat.dolby10, video)) {
      return true;
    }
    final base = mobileAv1Dolby10Base(kind);
    if (base == null) return false;
    if (localP10Software(video)) return true;
    if (manualSoftware) return false;
    if (await extendedHdr.supports(base, video) &&
        (displays.contains(base.displayType) || localToneMap || processWithMpv)) {
      return true;
    }
    return (localToneMap || processWithMpv) && await extraVideo.supports(video);
  }

  late final List<PlaybackPlan> plans;
  try {
    plans = fixedPlans ?? await api.negotiateSources(
      item,
      directPlayOnly: mode.directPlayOnly,
      maxStreamingBitrate: mode.maxStreamingBitrate,
      preferDirectWithEmbeddedPgs: mode == MobileSourceMode.originalPreferred,
      preferLocalSubtitles: allowAllOriginalTracks && mode.directPlayOnly,
      mediaSourceId: mediaSourceId,
      audioStreamIndex: audioStreamIndex,
      startAt: resumeAt,
      onSourceMetadata: onSourceMetadata,
      deviceProfile: originalProfile(),
      scopedOriginalProfile: canProbeP10 || (canProbeHdr10 &&
              (displays.contains(MobileHdrFormat.hdr10.displayType) ||
                  allowMpvP5 || processWithMpv))
          ? (tracks) async {
              final videos = tracks.where((track) => track.type == 'Video');
              if (videos.length != 1) return null;
              final video = videos.single;
              final kind = hdrSourceKind(video);
              if (canProbeP10 && kind != null && mobileAv1Dolby10(kind)) {
                if (!await canUseP10(video, kind)) return null;
                final range = switch (video.videoRangeType?.trim().toLowerCase()) {
                  'dovi' => 'DOVI',
                  'doviwithhdr10' => 'DOVIWithHDR10',
                  'doviwithhlg' => 'DOVIWithHLG',
                  _ => null,
                };
                return range == null ? null : originalProfile(scopedAv1Range: range);
              }
              if (!canProbeHdr10) return null;
              if ((allowMpvP5 || processWithMpv) &&
                  kind == MobileHdrSourceKind.dv5 &&
                  (manualSoftware
                      ? local.acceptsManual(video)
                      : await capabilities.supportsHevc(video))) {
                return originalProfile(scopedDolby81: true);
              }
              // Only this exact edition with explicit Profile 8 + BL1 is
              // allowed to negotiate the server's coarse DOVI enum.
              if (video.videoRangeType?.trim().toLowerCase() != 'dovi' ||
                  hdrSourceKind(video) != MobileHdrSourceKind.dv81 ||
                  !await extendedHdr.supports(MobileHdrFormat.hdr10, video)) {
                return null;
              }
              return originalProfile(scopedDolby81: true);
            }
          : null,
    );
  } on JellyfinNoPlaybackPath {
    if (mode != MobileSourceMode.originalPreferred) rethrow;
    // The first negotiation can throw before the track-level fallback runs.
    // Ask Jellyfin once for a compatible H.264/AAC stream, never manufacture
    // a static URL or send this request for strict-original playback.
    final fallback = await api.negotiateSources(
      item,
      forceVideoTranscode: true,
      allowAudioStreamCopy: false,
      deviceProfile: androidSourceProfile(mode),
    );
    return selectMobileSource(
      fallback,
      mode: mode,
      resumeAt: item.resumeAt,
      unsupportedVideoSources:
          fallback.map((plan) => plan.mediaSourceId).toSet(),
      requireEncodedAudio: true,
    );
  }

  if (canProbeHevc || canProbeAv1 || canProbeVp9 || canProbeP10) {
    final staticHevc = <String>{};
    for (final plan in plans) {
      final videos =
          plan.tracks.where((track) => track.type == 'Video').toList();
      final container = plan.container?.split(',').first.trim().toLowerCase();
      if (!plan.isHdr ||
          !plan.supportsDirectPlay ||
          plan.directUrl == null ||
          videos.length != 1) {
        continue;
      }
      final video = videos.single;
      final codec = mobileHdrCodec(video);
      final kind = hdrSourceKind(video);
      final p10 = canProbeP10 && mobileAv1Dolby10(kind);
      final allowedContainer = switch (codec) {
        'hevc' => canProbeHevc &&
            const {'mkv', 'mp4', 'm4v', 'mov'}.contains(container),
        'av1' => (canProbeAv1 || p10) &&
            const {'mkv', 'webm', 'mp4', 'm4v'}.contains(container),
        'vp9' => canProbeVp9 && const {'mkv', 'webm'}.contains(container),
        _ => false,
      };
      if (!allowedContainer && (!allowAllOriginalTracks ||
          !const {'hevc', 'av1', 'vp9'}.contains(codec))) {
        continue;
      }
      if (kind == null) continue;
      if (p10 && (manualSoftware || processWithMpv)) {
        final base = mobileAv1Dolby10Base(kind);
        if (base != null && (localP10Software(video) ||
            (!manualSoftware && (await extendedHdr.supports(base, video) ||
                await extraVideo.supports(video))))) {
          final output = displays.contains(base.displayType) ? base
              : displays.contains(2) ? MobileHdrFormat.hdr10
              : displays.contains(3) ? MobileHdrFormat.hlg : MobileHdrFormat.sdrBase;
          if (manualSoftware) softwareSources.add(plan.mediaSourceId);
          hdrRoutes[plan.mediaSourceId] = MobileHdrRoute(
            kind, output, localProcessed: true,
          );
        }
        continue;
      }
      pathsForLocalToneMap[plan.mediaSourceId] = (kind, video, codec);
      final requestLocalP5 = allowMpvP5 && kind == MobileHdrSourceKind.dv5 &&
          !(allowNativeDolby && displays.contains(1) &&
              await extendedHdr.supports(MobileHdrFormat.dolby5, video));
      if (processWithMpv || requestLocalP5) {
        final decodable = manualSoftware
            ? local.acceptsManual(video)
            : codec == 'hevc'
                ? await capabilities.supportsHevc(video)
                : await extraVideo.supports(video);
        if (decodable) {
          if (manualSoftware) softwareSources.add(plan.mediaSourceId);
          hdrRoutes[plan.mediaSourceId] = MobileHdrRoute(
            kind,
            displays.contains(2) && kind != MobileHdrSourceKind.dv82
                ? MobileHdrFormat.hdr10
                : MobileHdrFormat.sdrBase,
            localProcessed: true,
          );
          continue;
        }
      }
      if (manualSoftware) {
        if (media3Software && local.acceptsManual(video)) {
          final format = switch (kind) {
            MobileHdrSourceKind.hdr10 => MobileHdrFormat.hdr10,
            MobileHdrSourceKind.hlg => MobileHdrFormat.hlg,
            _ => null,
          };
          if (format != null && displays.contains(format.displayType)) {
            hdrRoutes[plan.mediaSourceId] = MobileHdrRoute(kind, format);
            softwareSources.add(plan.mediaSourceId);
          }
        }
        continue;
      }
      final needsMedia3TrueHd = media3TrueHd &&
          kind == MobileHdrSourceKind.dv81 &&
          container == 'mkv' &&
          audio.selectedCodec(plan) == 'truehd' &&
          (audio.media3 || audio.hasKnownIncompatibleAudio(plan)) &&
          (plan.directUrl?.scheme == 'https' ||
              mobileLanSessions[api]?.permits(plan.directUrl!) == true);
      for (final output in hdrOutputOrder(kind, codec: codec)) {
        final usesDolby = output.dolbyProfile != null;
        if (needsMedia3TrueHd && output != MobileHdrFormat.hdr10) continue;
        if (usesDolby &&
            (!allowNativeDolby ||
                (!allowAllOriginalTracks &&
                    !const {'mkv', 'mp4', 'm4v'}.contains(container)) ||
                (plan.directUrl?.scheme != 'https' &&
                    mobileLanSessions[api]?.permits(plan.directUrl!) !=
                        true))) {
          continue;
        }
        final allowed = codec == 'hevc' && kind == MobileHdrSourceKind.hdr10
            ? advertiseHdr10 && await hdr10.supportsHdr10Video(video)
            : (output == MobileHdrFormat.sdrBase ||
                    displays.contains(output.displayType)) &&
                await extendedHdr.supports(output, video);
        if (allowed) {
          hdrRoutes[plan.mediaSourceId] = MobileHdrRoute(
            kind,
            output,
            media3Hdr10Base: needsMedia3TrueHd,
          );
          if (codec == 'hevc' && kind == MobileHdrSourceKind.hdr10) {
            staticHevc.add(plan.mediaSourceId);
          }
          break;
        }
      }
    }
    // A dock or display can change during negotiation. Recheck only the
    // display capability that justified each proposed route.
    if (staticHevc.isNotEmpty && !await hdr10.displaySupportsHdr10()) {
      hdrRoutes.removeWhere((id, _) => staticHevc.contains(id));
    }
    if (hdrRoutes.entries.any(
      (entry) =>
          !staticHevc.contains(entry.key) &&
          entry.value.output.displayType != 0,
    )) {
      final current = await extendedHdr.displayTypes();
      hdrRoutes.removeWhere(
        (id, route) =>
            !staticHevc.contains(id) && !route.localProcessed &&
            route.output.displayType != 0 &&
            !current.contains(route.output.displayType),
      );
    }
  }

  if (localToneMap) {
    for (final entry in pathsForLocalToneMap.entries) {
      if (hdrRoutes.containsKey(entry.key)) continue;
      final (kind, video, codec) = entry.value;
      final base = mobileSdrToneMapBase(kind);
      if (base == null) continue;
      // Do not infer a 10-bit decode from SDR support or from a display's
      // advertised HDR formats. For Dolby, only use declared PQ/HLG bases.
      final exact = codec == 'hevc' && kind == MobileHdrSourceKind.hdr10
          ? await hdr10.supportsHdr10Video(video)
          : await extendedHdr.supports(base, video);
      // Some SDR devices expose Main10/Profile 2 but don't advertise an
      // HDR presentation profile. A verified 10-bit decoder may still
      // supply pixels; the actual PQ/HLG readback gates display at startup.
      final supported = exact ||
          (codec == 'hevc' &&
              hevcProfile(video) == 'main 10' &&
              await capabilities.supportsHevc(video)) ||
          (const {'av1', 'vp9'}.contains(codec) &&
              const {'av1-10', 'vp9-10'}.contains(extraVideoMode(video)) &&
              await extraVideo.supports(video));
      if ((manualSoftware && local.acceptsManual(video)) ||
          (!manualSoftware && supported)) {
        hdrRoutes[entry.key] = MobileHdrRoute(kind, base, toneMapToSdr: true);
        if (manualSoftware) softwareSources.add(entry.key);
      }
    }
  }

  // A codec family in PlaybackInfo is not proof that the device can decode
  // this edition's profile, dimensions and frame rate.
  final unsupported = <String>{};
  final audioUnsupported = <String>{};
  for (final plan in plans) {
    if (!allowAllOriginalTracks && audio.hasKnownIncompatibleAudio(plan) &&
        hdrRoutes[plan.mediaSourceId]?.media3Hdr10Base != true) {
      audioUnsupported.add(plan.mediaSourceId);
    }
    if (await unsupportedVideo(plan, rememberSoftware: true)) {
      unsupported.add(plan.mediaSourceId);
    }
  }

  MobileVideoSource? selected;
  JellyfinApiException? selectionError;
  try {
    selected = selectMobileSource(
      plans,
      mode: mode,
      resumeAt: resumeAt ?? item.resumeAt,
      unsupportedVideoSources: unsupported,
      unsupportedAudioSources: audioUnsupported,
      hdrRoutes: hdrRoutes,
      softwareSources: softwareSources,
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
      final blockedHdr = plans.any(
        (plan) => plan.isHdr && !hdrRoutes.containsKey(plan.mediaSourceId),
      );
      if (fixedOriginal && unsupported.isNotEmpty) {
        final rejected = plans.firstWhere(
          (plan) => unsupported.contains(plan.mediaSourceId) &&
              (!blockedHdr || plan.isHdr),
        );
        final video = rejected.videoTrack;
        final rawCodec = video?.codec?.toUpperCase() ?? '';
        final codec = RegExp(r'^[A-Z0-9_.+-]{1,24}
      throw const MobileAudioOriginalUnsupported('当前播放器不能解码这条音轨。');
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
        deviceProfile: androidSourceProfile(
          mode,
          hevcProfiles: profiles,
          extraVideoModes: extraModes,
          audio: audio,
          preserveHevcForAudioFallback: preserveHevc,
        ),
      );
      // Re-check fresh metadata if the server offered other editions.
      final rejectedVideo = {...unsupported};
      for (final plan in fallback) {
        if (plan.isHdr || await unsupportedVideo(plan)) {
          rejectedVideo.add(plan.mediaSourceId);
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
  Map<String, MobileHdrRoute> hdrRoutes = const {},
  Set<String> softwareSources = const {},
  bool requireEncodedAudio = false,
  Set<String> verifiedHdrVideoCopy = const {},
}) {
  MobileVideoSource? best;
  var bestRank = 99;
  final candidates = plans.toList(growable: false);
  final editions = candidates.map((plan) => plan.mediaSourceId).toSet().length;
  for (final plan in candidates) {
    final requested = resumeAt ?? plan.item.resumeAt;
    final resume = requested < Duration.zero ? Duration.zero : requested;
    final cap = mode.maxStreamingBitrate;
    final bitrate = plan.bitrate;
    final canUseStatic =
        cap == null || (bitrate != null && bitrate > 0 && bitrate <= cap);
    final direct = plan.directUrl;
    final videoUnsupported = unsupportedVideoSources.contains(
      plan.mediaSourceId,
    );
    final audioUnsupported = unsupportedAudioSources.contains(
      plan.mediaSourceId,
    );
    if (!requireEncodedAudio &&
        !audioUnsupported &&
        !videoUnsupported &&
        canUseStatic &&
        plan.supportsDirectPlay &&
        direct != null &&
        (!plan.isHdr || hdrRoutes.containsKey(plan.mediaSourceId))) {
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
        sourceCount: editions,
        hdrRoute: hdrRoutes[plan.mediaSourceId],
        softwareDecode: softwareSources.contains(plan.mediaSourceId),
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
    // Only the explicit AAC-encode/video-copy helper can offer a verified
    // HDR audio-only stream. The ordinary SDR compatibility path stays closed.
    final hdrAudioOnly = plan.isHdr && !videoUnsupported &&
        delivery == VideoDelivery.audioTranscode &&
        verifiedHdrVideoCopy.contains(plan.mediaSourceId) &&
        hdrRoutes.containsKey(plan.mediaSourceId) &&
        _hasExplicitAacEncode(server);
    if ((plan.isHdr || videoUnsupported) &&
        delivery != VideoDelivery.videoTranscode && !hdrAudioOnly) {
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
      sourceCount: editions,
      hdrRoute: hdrAudioOnly ? hdrRoutes[plan.mediaSourceId] : null,
      softwareDecode: (delivery == VideoDelivery.remux ||
              delivery == VideoDelivery.audioTranscode) &&
          softwareSources.contains(plan.mediaSourceId),
    );
  }
  if (best != null) return best;
  if (candidates.isNotEmpty &&
      candidates.every(
        (plan) =>
            plan.videoTrack != null &&
            hdrSourceKind(plan.videoTrack!) == MobileHdrSourceKind.dv5,
      )) {
    throw JellyfinApiException(
      mode.directPlayOnly
          ? '杜比视界 P5 没有 HDR10/HLG 兼容底层，当前内核不能原生直放。切到原画优先可尝试 Jellyfin 色调映射。'
          : '杜比视界 P5 没有兼容底层，Jellyfin 没有返回可用的转换流。请检查服务器色调映射和转码权限。',
    );
  }

  final reasons = {
    for (final plan in candidates)
      if (!plan.supportsDirectPlay) ...plan.knownServerDeliveryReasons,
  };
  final detail =
      reasons.isEmpty ? '' : ' Jellyfin 原因：${reasons.take(3).join('、')}。';
  final message = switch (mode) {
    MobileSourceMode.originalOnly => '强制原画：服务器没有返回可在当前安卓设备上直放的版本。',
    MobileSourceMode.originalPreferred => '服务器没有返回适合安卓的直放或兼容流，请检查片源及账号的转码权限。',
    MobileSourceMode.smooth => '服务器没有返回符合 12 Mbps 目标的安卓播放链接，可改用原画优先重试。',
  };
  throw JellyfinApiException('$message$detail');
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
).hasMatch(rawCodec)
            ? rawCodec
            : '';
        final depth = video?.bitDepth;
        final format = [
          if (codec.isNotEmpty) codec,
          if (depth != null && depth > 0 && depth <= 32) '$depth 位',
        ].join(' / ');
        final detail = format.isEmpty ? '' : '（$format）';
        if (video != null && hdrSourceKind(video) == MobileHdrSourceKind.dv5) {
          throw const MobileOriginalUnsupported(
              'Jellyfin 已允许直放，但本机当前没有可用的杜比视界 P5 播放路径；P5 没有 HDR10/HLG 兼容底层。');
        }
        throw MobileOriginalUnsupported(blockedHdr
            ? 'Jellyfin 已允许直放，但本机当前没有可用的 HDR 播放路径$detail。'
            : 'Jellyfin 已允许直放，但本机当前没有可用的视频解码路径$detail。');
      }
      if (blockedHdr) {
        throw const MobileOriginalUnsupported('当前 HDR 原片没有受支持的播放路径。');
      }
      if (unsupported.isNotEmpty) {
        throw const MobileOriginalUnsupported('本机未确认支持该片源的视频规格。');
      }
      throw const MobileAudioOriginalUnsupported('当前播放器不能解码这条音轨。');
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
        deviceProfile: androidSourceProfile(
          mode,
          hevcProfiles: profiles,
          extraVideoModes: extraModes,
          audio: audio,
          preserveHevcForAudioFallback: preserveHevc,
        ),
      );
      // Re-check fresh metadata if the server offered other editions.
      final rejectedVideo = {...unsupported};
      for (final plan in fallback) {
        if (plan.isHdr || await unsupportedVideo(plan)) {
          rejectedVideo.add(plan.mediaSourceId);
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
  Map<String, MobileHdrRoute> hdrRoutes = const {},
  Set<String> softwareSources = const {},
  bool requireEncodedAudio = false,
  Set<String> verifiedHdrVideoCopy = const {},
}) {
  MobileVideoSource? best;
  var bestRank = 99;
  final candidates = plans.toList(growable: false);
  final editions = candidates.map((plan) => plan.mediaSourceId).toSet().length;
  for (final plan in candidates) {
    final requested = resumeAt ?? plan.item.resumeAt;
    final resume = requested < Duration.zero ? Duration.zero : requested;
    final cap = mode.maxStreamingBitrate;
    final bitrate = plan.bitrate;
    final canUseStatic =
        cap == null || (bitrate != null && bitrate > 0 && bitrate <= cap);
    final direct = plan.directUrl;
    final videoUnsupported = unsupportedVideoSources.contains(
      plan.mediaSourceId,
    );
    final audioUnsupported = unsupportedAudioSources.contains(
      plan.mediaSourceId,
    );
    if (!requireEncodedAudio &&
        !audioUnsupported &&
        !videoUnsupported &&
        canUseStatic &&
        plan.supportsDirectPlay &&
        direct != null &&
        (!plan.isHdr || hdrRoutes.containsKey(plan.mediaSourceId))) {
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
        sourceCount: editions,
        hdrRoute: hdrRoutes[plan.mediaSourceId],
        softwareDecode: softwareSources.contains(plan.mediaSourceId),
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
    // Only the explicit AAC-encode/video-copy helper can offer a verified
    // HDR audio-only stream. The ordinary SDR compatibility path stays closed.
    final hdrAudioOnly = plan.isHdr && !videoUnsupported &&
        delivery == VideoDelivery.audioTranscode &&
        verifiedHdrVideoCopy.contains(plan.mediaSourceId) &&
        hdrRoutes.containsKey(plan.mediaSourceId) &&
        _hasExplicitAacEncode(server);
    if ((plan.isHdr || videoUnsupported) &&
        delivery != VideoDelivery.videoTranscode && !hdrAudioOnly) {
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
      sourceCount: editions,
      hdrRoute: hdrAudioOnly ? hdrRoutes[plan.mediaSourceId] : null,
      softwareDecode: (delivery == VideoDelivery.remux ||
              delivery == VideoDelivery.audioTranscode) &&
          softwareSources.contains(plan.mediaSourceId),
    );
  }
  if (best != null) return best;
  if (candidates.isNotEmpty &&
      candidates.every(
        (plan) =>
            plan.videoTrack != null &&
            hdrSourceKind(plan.videoTrack!) == MobileHdrSourceKind.dv5,
      )) {
    throw JellyfinApiException(
      mode.directPlayOnly
          ? '杜比视界 P5 没有 HDR10/HLG 兼容底层，当前内核不能原生直放。切到原画优先可尝试 Jellyfin 色调映射。'
          : '杜比视界 P5 没有兼容底层，Jellyfin 没有返回可用的转换流。请检查服务器色调映射和转码权限。',
    );
  }

  final reasons = {
    for (final plan in candidates)
      if (!plan.supportsDirectPlay) ...plan.knownServerDeliveryReasons,
  };
  final detail =
      reasons.isEmpty ? '' : ' Jellyfin 原因：${reasons.take(3).join('、')}。';
  final message = switch (mode) {
    MobileSourceMode.originalOnly => '强制原画：服务器没有返回可在当前安卓设备上直放的版本。',
    MobileSourceMode.originalPreferred => '服务器没有返回适合安卓的直放或兼容流，请检查片源及账号的转码权限。',
    MobileSourceMode.smooth => '服务器没有返回符合 12 Mbps 目标的安卓播放链接，可改用原画优先重试。',
  };
  throw JellyfinApiException('$message$detail');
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

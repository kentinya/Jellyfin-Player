import 'jellyfin_api.dart';

// Empty codec and container fields let Jellyfin offer the original file.
// The local decoder determines whether that file can be played.
const _desktopOriginalProfile = <String, Object?>{
  'Name': 'Jellyfin Cinema Desktop · Original',
  'MaxStreamingBitrate': null,
  'MaxStaticBitrate': null,
  'DirectPlayProfiles': [
    {'Type': 'Video', 'Container': '', 'VideoCodec': '', 'AudioCodec': ''},
    {'Type': 'Audio', 'Container': '', 'AudioCodec': ''},
  ],
  'CodecProfiles': [],
  'TranscodingProfiles': [],
  'SubtitleProfiles': [
    {'Format': 'srt', 'Method': 'External'},
    {'Format': 'subrip', 'Method': 'External'},
    {'Format': 'vtt', 'Method': 'External'},
    {'Format': 'webvtt', 'Method': 'External'},
    {'Format': 'ttml', 'Method': 'External'},
    {'Format': 'srt', 'Method': 'Embed'},
    {'Format': 'subrip', 'Method': 'Embed'},
    {'Format': 'mov_text', 'Method': 'Embed'},
    {'Format': 'ass', 'Method': 'Embed'},
    {'Format': 'ssa', 'Method': 'Embed'},
    {'Format': 'sub', 'Method': 'Embed'},
    {'Format': 'pgs', 'Method': 'Embed'},
    {'Format': 'pgssub', 'Method': 'Embed'},
    {'Format': 'hdmv_pgs_subtitle', 'Method': 'Embed'},
    {'Format': 'dvdsub', 'Method': 'Embed'},
    {'Format': 'vobsub', 'Method': 'Embed'},
    {'Format': 'idx', 'Method': 'Embed'},
    {'Format': 'dvbsub', 'Method': 'Embed'},
    {'Format': 'dvb_subtitle', 'Method': 'Embed'},
  ],
};

Future<List<PlaybackPlan>> negotiateDesktopOriginal(
  JellyfinApi api,
  JellyfinItem item, {
  Duration? startAt,
}) async {
  try {
    return await api.negotiateSources(
      item,
      deviceProfile: _desktopOriginalProfile,
      directPlayOnly: true,
      preferLocalSubtitles: true,
      startAt: startAt,
    );
  } on JellyfinNoPlaybackPath {
    throw const JellyfinNoPlaybackPath('Jellyfin 没有返回可直放的原片。');
  }
}

enum VideoPlaybackMode {
  originalPreferred('原画优先', '优先直放，必要时转码'),
  originalOnly('强制原画', '只直放，不重封装或转码'),
  smoothPreferred('流畅优先', '按 12 Mbps 协商，可转码');

  const VideoPlaybackMode(this.label, this.description);

  final String label;
  final String description;

  bool get directPlayOnly => this == originalOnly;
  int? get maxStreamingBitrate => this == smoothPreferred ? 12000000 : null;
}

// Session-only settings until persistent preferences are introduced.
abstract final class PlaybackPreferences {
  static VideoPlaybackMode videoMode = VideoPlaybackMode.originalPreferred;
  static bool hardwareAcceleration = true;
  static bool multichannelAudio = true;
  static VideoAudioAccess videoAudioAccess = VideoAudioAccess.shared;
}


// A requested mode is not proof of the operating system's active share mode.
enum VideoAudioAccess {
  shared('共享（默认）'),
  exclusive('优先请求 WASAPI 独占');

  const VideoAudioAccess(this.label);
  final String label;

  bool shouldRequest({required bool windows, required bool isAudio}) =>
      this == exclusive && windows && !isAudio;
}

/// Optional forward-packet cache for high-bitrate network video. This changes
/// the cap, not how long startup is gated, and leaves the back cache untouched.
abstract final class VideoBufferProfile {
  static const property = 'options/demuxer-max-bytes';
  static const highBytes = 192 * 1024 * 1024;

  static String? request({
    required bool enabled,
    required bool windows,
    required bool isAudio,
  }) =>
      enabled && windows && !isAudio ? '$highBytes' : null;
}

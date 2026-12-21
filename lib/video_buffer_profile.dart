/// Optional forward-packet cache for high-bitrate network video. This changes
/// the cap, not how long startup is gated, and leaves the back cache untouched.
abstract final class VideoBufferProfile {
  static const property = 'options/demuxer-max-bytes';
  static const legacyMiB = 192;
  static const maxMiB = 1024;

  static bool isValid(int? value) =>
      value != null && value >= 1 && value <= maxMiB;

  static String? request({
    required int? sizeMiB,
    required bool windows,
    required bool isAudio,
  }) =>
      windows && !isAudio && sizeMiB != null && isValid(sizeMiB)
          ? '${sizeMiB * 1024 * 1024}'
          : null;
}

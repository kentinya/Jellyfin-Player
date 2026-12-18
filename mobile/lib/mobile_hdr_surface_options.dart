class MobileHdrSurfaceHandle {
  const MobileHdrSurfaceHandle(this.window, this.width, this.height);

  final int window, width, height;

  static MobileHdrSurfaceHandle? parse(Object? raw) {
    if (raw is! Map) return null;
    final window = raw['window'], width = raw['width'], height = raw['height'];
    if (window is! int ||
        window <= 0 ||
        width is! int ||
        width <= 0 ||
        width > 16384 ||
        height is! int ||
        height <= 0 ||
        height > 16384) {
      return null;
    }
    return MobileHdrSurfaceHandle(window, width, height);
  }
}

/// Test-only player instance, never applied to the standard Flutter texture.
List<(String, String)> nativeHdrOptions(
  MobileHdrSurfaceHandle surface, {
  String codec = 'hevc',
  bool dolby5ToSdr = false,
  bool allowDolby5Software = false,
}) =>
    [
      // mpv's Android wid is a global reference to android.view.Surface.
      // Set wid before the Android video renderer so it never starts unattached.
      ('vo', 'null'),
      ('android-surface-size', '${surface.width}x${surface.height}'),
      ('wid', '${surface.window}'),
      ('hwdec', dolby5ToSdr ? 'mediacodec-copy' : 'mediacodec'),
      ('hwdec-codecs', codec),
      if (dolby5ToSdr) ...[
        ('gpu-context', 'android'),
        ('gpu-api', 'opengl'),
        ('hwdec-software-fallback', allowDolby5Software ? 'yes' : 'no'),
        ('target-colorspace-hint', 'no'),
        ('target-prim', 'bt.709'),
        ('target-trc', 'srgb'),
        ('target-peak', '100'),
        ('vo', 'gpu-next'),
      ] else
        ('vo', 'mediacodec_embed'),
    ];

bool isNativeHdrPath(String? output, String? hardwareDecoder) =>
    output?.trim() == 'mediacodec_embed' &&
    hardwareDecoder?.trim() == 'mediacodec';

/// Independently require decoded Dolby metadata and a real SDR render target.
/// Container profile alone cannot prove that MediaCodec carried the RPU.
bool isDolby5SdrOutput({
  required String renderer,
  required String decoder,
  required String matrix,
  required String profile,
  required String targetGamma,
  required String targetPrimaries,
  bool allowSoftware = false,
}) {
  String norm(String v) => v.trim().toLowerCase();
  return norm(renderer) == 'gpu-next' &&
      (norm(decoder) == 'mediacodec-copy' ||
          (allowSoftware && norm(decoder) == 'no')) &&
      norm(matrix) == 'dolbyvision' &&
      // The route already checked this exact Jellyfin edition for P5.
      // Some containers have no track-level profile; a contradictory
      // reported profile is never allowed. Frame-side evidence is required
      // regardless of whether the track reports a profile.
      const {'', '5'}.contains(norm(profile)) &&
      const {'srgb', 'gamma2.2', 'bt.1886', 'bt1886'}
          .contains(norm(targetGamma)) &&
      const {'bt.709', 'bt709'}.contains(norm(targetPrimaries));
}

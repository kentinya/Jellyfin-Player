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
}) =>
    [
      // mpv's Android wid is a global reference to android.view.Surface.
      // Set wid before the Android video renderer so it never starts unattached.
      ('vo', 'null'),
      ('android-surface-size', '${surface.width}x${surface.height}'),
      ('wid', '${surface.window}'),
      ('hwdec', 'mediacodec'),
      ('vid', 'auto'),
      ('hwdec-codecs', codec),
      ('vo', 'mediacodec_embed'),
    ];

bool isNativeHdrPath(String? output, String? hardwareDecoder) =>
    output?.trim() == 'mediacodec_embed' &&
    hardwareDecoder?.trim() == 'mediacodec';

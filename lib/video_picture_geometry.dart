import 'playback_probe.dart';

typedef _Size = ({int width, int height});

/// On native gpu-next the OSD is drawn in the renderer's pixel coordinates.
/// Its margins are relative to the video, not the monitor or Flutter window.
class VideoPictureGeometry {
  VideoPictureGeometry(this.probe, {required this.nativeSurface});

  final PlaybackProbe probe;
  final bool nativeSurface;

  static const properties = [
    'video-dec-params/w',
    'video-dec-params/h',
    'video-out-params/w',
    'video-out-params/h',
    'video-out-params/crop-w',
    'video-out-params/crop-h',
    'video-out-params/rotate',
    'osd-dimensions/w',
    'osd-dimensions/h',
    'osd-dimensions/par',
    'osd-dimensions/ml',
    'osd-dimensions/mr',
    'osd-dimensions/mt',
    'osd-dimensions/mb',
  ];

  int? _integer(String key) => int.tryParse(probe.read(key) ?? '');

  _Size? _dimensions(String prefix) {
    final width = _integer('$prefix/w');
    final height = _integer('$prefix/h');
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return (width: width, height: height);
  }

  _Size? get _rendered {
    if (!nativeSurface ||
        probe.read('current-vo') != 'gpu-next' ||
        double.tryParse(probe.read('osd-dimensions/par') ?? '') != 1) {
      return null;
    }
    final window = _dimensions('osd-dimensions');
    final left = _integer('osd-dimensions/ml');
    final right = _integer('osd-dimensions/mr');
    final top = _integer('osd-dimensions/mt');
    final bottom = _integer('osd-dimensions/mb');
    if (window == null ||
        left == null ||
        right == null ||
        top == null ||
        bottom == null ||
        left < 0 ||
        right < 0 ||
        top < 0 ||
        bottom < 0) {
      // Negative margins can mean the video is clipped. The OSD alone no
      // longer tells us how many original samples the visible area represents.
      return null;
    }
    if (left >= window.width ||
        right >= window.width ||
        top >= window.height ||
        bottom >= window.height) {
      return null;
    }
    final width = window.width - left - right;
    final height = window.height - top - bottom;
    return width > 0 && height > 0 ? (width: width, height: height) : null;
  }

  _Size? get _rendererInput {
    final frame = _dimensions('video-out-params');
    if (frame == null) return null;
    final cropWidth = _integer('video-out-params/crop-w');
    final cropHeight = _integer('video-out-params/crop-h');
    if ((cropWidth == null) != (cropHeight == null)) return null;
    final width = cropWidth ?? frame.width;
    final height = cropHeight ?? frame.height;
    if (width <= 0 ||
        height <= 0 ||
        width > frame.width ||
        height > frame.height) {
      return null;
    }
    return switch (_integer('video-out-params/rotate')) {
      0 || 180 => (width: width, height: height),
      90 || 270 => (width: height, height: width),
      _ => null,
    };
  }

  static String? _label(_Size? size) =>
      size == null ? null : '${size.width} × ${size.height}';

  String? get decoded => _label(_dimensions('video-dec-params'));
  String? get rendererInput =>
      _label(_rendered == null ? null : _rendererInput);
  String? get rendered => _label(_rendered);

  String? get scaling {
    final input = _rendererInput;
    final output = _rendered;
    if (input == null || output == null) return null;
    final x = output.width.compareTo(input.width);
    final y = output.height.compareTo(input.height);
    if (x == 0 && y == 0) return '1:1';
    if (x >= 0 && y >= 0) return '放大';
    if (x <= 0 && y <= 0) return '缩小';
    return x > 0 ? '横向放大、纵向缩小' : '横向缩小、纵向放大';
  }
}

/// Defaults shared by Flutter/mpv and the native Media3 text renderer.
abstract final class MobileCaptionStyle {
  static const primaryScale = .048;
  static const secondaryScale = .042;
  static const minimumSize = 12.0;
  static const primaryMaximumSize = 30.0;
  static const secondaryMaximumSize = 24.0;
  static const edgeScale = .105;
  static const minimumEdge = .75;
  static const maximumEdge = 2.6;

  static double size(double videoHeight, {bool secondary = false}) =>
      (videoHeight * (secondary ? secondaryScale : primaryScale)).clamp(
          minimumSize, secondary ? secondaryMaximumSize : primaryMaximumSize);

  static double stroke(double textSize) =>
      (textSize * edgeScale).clamp(minimumEdge, maximumEdge);

  static const native = {
    'primaryScale': primaryScale,
    'secondaryScale': secondaryScale,
    'minimumSize': minimumSize,
    'primaryMaximumSize': primaryMaximumSize,
    'secondaryMaximumSize': secondaryMaximumSize,
    'edgeScale': edgeScale,
    'minimumEdge': minimumEdge,
    'maximumEdge': maximumEdge,
  };
}

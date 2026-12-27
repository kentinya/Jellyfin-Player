import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'cinema_glass.dart';

Color cinemaHomeShade(CinemaGlassPalette palette, Color? sample,
    {required bool highContrast}) {
  if (sample == null || highContrast) return palette.canvas;
  return Color.lerp(palette.canvas, sample, palette.isDark ? .64 : .19)!;
}

typedef CinemaHomeTintSink = void Function(Object owner, Color? sample,
    {required bool release});

/// Tints just the home backdrop from the currently visible hero. This keeps
/// scrolling content and image caches independent of the color transition.
class CinemaHomeAtmosphere extends StatefulWidget {
  const CinemaHomeAtmosphere({
    super.key,
    required this.child,
    this.source,
    this.active = true,
  });
  final Widget child;
  final Object? source;
  final bool active;

  static CinemaHomeTintSink? sinkOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_TintBinding>()?.update;

  @override
  State<CinemaHomeAtmosphere> createState() => _CinemaHomeAtmosphereState();
}

class _CinemaHomeAtmosphereState extends State<CinemaHomeAtmosphere> {
  Object? _owner;
  Color? _sample;
  Timer? _sourceHold;

  @override
  void didUpdateWidget(CinemaHomeAtmosphere oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.source, oldWidget.source)) return;
    _owner = null;
    _sourceHold?.cancel();
    _sourceHold = null;
    if (_sample == null) return;
    // Bridge an artwork decode on the new server without pulsing through the
    // default canvas. If the new home has no artwork, ease back to the theme.
    _sourceHold = Timer(const Duration(milliseconds: 700), () {
      _sourceHold = null;
      setState(() => _sample = null);
    });
  }

  void _update(Object owner, Color? sample, {required bool release}) {
    if (!mounted || (release && _owner != owner)) return;
    _owner = release ? null : owner;
    final shade = release ? null : sample;
    if (_sourceHold != null) {
      if (shade == null) return;
      _sourceHold?.cancel();
      _sourceHold = null;
    }
    if (_sample == shade) return;
    setState(() => _sample = shade);
  }

  @override
  void dispose() {
    _sourceHold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        color: cinemaHomeShade(
            CinemaGlassPalette.of(context), widget.active ? _sample : null,
            highContrast: MediaQuery.highContrastOf(context)),
        child: Material(
          type: MaterialType.transparency,
          child: _TintBinding(update: _update, child: widget.child),
        ),
      );
}

class _TintBinding extends InheritedWidget {
  const _TintBinding({required this.update, required super.child});
  final CinemaHomeTintSink update;

  @override
  bool updateShouldNotify(_TintBinding oldWidget) => false;
}

/// Sample a tiny version of the decoded poster that is already being painted.
/// No listing, extra network request, or full-size pixel readback is needed.
Future<Color?> sampleCinemaArtwork(ui.Image image) async {
  const side = 20;
  final pictureRecorder = ui.PictureRecorder();
  final canvas = Canvas(pictureRecorder);
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(image.width * .08, image.height * .12, image.width * .84,
        image.height * .80),
    const Rect.fromLTWH(0, 0, 20, 20),
    Paint()..filterQuality = FilterQuality.low,
  );
  final picture = pictureRecorder.endRecording();
  final ui.Image thumbnail;
  try {
    thumbnail = picture.toImageSync(side, side);
  } finally {
    picture.dispose();
  }
  try {
    final data = await thumbnail.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    var weight = 0.0, red = 0.0, green = 0.0, blue = 0.0;
    for (var i = 0; i < data.lengthInBytes; i += 4) {
      if (data.getUint8(i + 3) < 192) continue;
      final r = data.getUint8(i);
      final g = data.getUint8(i + 1);
      final b = data.getUint8(i + 2);
      final light = (r * .2126 + g * .7152 + b * .0722) / 255;
      if (light < .12 || light > .89) continue;
      var max = r > g ? r : g;
      if (b > max) max = b;
      var min = r < g ? r : g;
      if (b < min) min = b;
      final w = (.28 + (max - min) / 255) * (1 - (light - .52).abs());
      weight += w;
      red += r * w;
      green += g * w;
      blue += b * w;
    }
    return weight <= 0
        ? null
        : Color.fromARGB(255, (red / weight).round(), (green / weight).round(),
            (blue / weight).round());
  } finally {
    thumbnail.dispose();
  }
}

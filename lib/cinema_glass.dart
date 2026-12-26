import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared light and dark materials. Art and video keep their original colors;
/// only the layers around them use this palette.
class CinemaGlassPalette {
  const CinemaGlassPalette._({
    required this.brightness,
    required this.canvas,
    required this.glow,
    required this.surface,
    required this.foreground,
    required this.muted,
    required this.accent,
    required this.selection,
    required this.highlight,
    required this.edge,
    required this.shadow,
    required this.warning,
  });

  static const light = CinemaGlassPalette._(
    brightness: Brightness.light,
    canvas: Color(0xFFF5F5F7),
    glow: Color(0xFFE4E5E9),
    surface: Color(0xFFFFFFFF),
    foreground: Color(0xFF1B1B1F),
    muted: Color(0xFF58585F),
    accent: Color(0xFF005DBD),
    selection: Color(0xFFE6E7EC),
    highlight: Color(0xFFFDFDFE),
    edge: Color(0x33808088),
    shadow: Color(0x1C121220),
    warning: Color(0xFF805114),
  );

  static const dark = CinemaGlassPalette._(
    brightness: Brightness.dark,
    canvas: Colors.black,
    glow: Color(0xFF242426),
    surface: Color(0xFF19191B),
    foreground: Color(0xFFF4F4F6),
    muted: Color(0xFFAEAFB4),
    accent: Color(0xFF299AFF),
    selection: Color(0xFF272729),
    highlight: Color(0xFF303033),
    edge: Color(0x42E5E5EA),
    shadow: Color(0x48000000),
    warning: Color(0xFFFFCB85),
  );

  final Brightness brightness;
  final Color canvas, glow, surface, foreground, muted, accent, selection;
  final Color highlight, edge, shadow, warning;

  bool get isDark => brightness == Brightness.dark;

  SystemUiOverlayStyle get systemBars => SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        statusBarBrightness: brightness,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: canvas,
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      );

  static CinemaGlassPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  static final _lightTheme = light._makeTheme();
  static final _darkTheme = dark._makeTheme();

  ThemeData get theme => isDark ? _darkTheme : _lightTheme;

  ThemeData _makeTheme() {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
    ).copyWith(
      surface: surface,
      onSurface: foreground,
      onSurfaceVariant: muted,
      primary: accent,
      onPrimary: isDark ? canvas : Colors.white,
      primaryContainer: selection,
      onPrimaryContainer: foreground,
      surfaceContainerHigh: surface,
      surfaceTint: Colors.transparent,
      outlineVariant: edge,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      appBarTheme: AppBarTheme(
        backgroundColor: canvas,
        foregroundColor: foreground,
        scrolledUnderElevation: 0,
        systemOverlayStyle: systemBars,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        selectedColor: accent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface.withValues(alpha: .78),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: edge),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: edge),
        ),
      ),
    );
  }

  Gradient get canvasGradient => RadialGradient(
        center: const Alignment(-.68, -.92),
        radius: 1.25,
        colors: [glow, canvas],
      );
}

class CinemaGlassCanvas extends StatelessWidget {
  const CinemaGlassCanvas({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
        color: CinemaGlassPalette.of(context).canvas,
        child: child,
      );
}

/// Thin smoked glass is reserved for controls that float over content.
class CinemaGlassPane extends StatelessWidget {
  const CinemaGlassPane({
    super.key,
    required this.child,
    this.radius = 24,
    this.blur = false,
    this.panel = false,
    this.shadow = true,
    this.opacity,
  });

  final Widget child;
  final double radius;
  final bool blur, panel, shadow;
  final double? opacity;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final corner = BorderRadius.circular(radius);
    final base =
        palette.isDark ? const Color(0xFF0B0B0D) : const Color(0xFFFFFFFF);
    final glass = DecoratedBox(
      decoration: BoxDecoration(
        color: highContrast
            ? palette.surface
            : base.withValues(
                alpha: opacity ?? (panel ? .88 : (palette.isDark ? .62 : .65))),
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: corner,
          border: Border.all(
            color: highContrast ? palette.muted : palette.edge,
            width: 1,
          ),
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
    final clipped = ClipRRect(
      borderRadius: corner,
      child: blur && !highContrast
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: glass,
            )
          : glass,
    );
    if (!shadow) return clipped;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corner,
        boxShadow: [
          BoxShadow(
              color: palette.shadow,
              blurRadius: 10,
              offset: const Offset(0, 3)),
        ],
      ),
      child: clipped,
    );
  }
}

AppBar cinemaPageBar(
  BuildContext context,
  String title, {
  List<Widget>? actions,
  bool embedded = false,
  bool compact = false,
}) {
  final theme = Theme.of(context);
  return AppBar(
    toolbarHeight: compact ? 56 : 64,
    leadingWidth: 46,
    automaticallyImplyLeading: !embedded,
    titleSpacing: embedded ? 16 : 12,
    titleTextStyle: theme.textTheme.headlineSmall?.copyWith(
      color: theme.colorScheme.onSurface,
      fontSize: 28,
      fontWeight: FontWeight.w700,
    ),
    title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    actions: actions,
  );
}

InputDecoration cinemaSearchPill(
  BuildContext context, {
  required String hint,
  Widget? trailing,
}) {
  final palette = CinemaGlassPalette.of(context);
  final pill = OutlineInputBorder(
    borderRadius: BorderRadius.circular(99),
    borderSide: BorderSide.none,
  );
  return InputDecoration(
    hintText: hint,
    hintMaxLines: 1,
    prefixIcon: const Icon(Icons.search_rounded, size: 22),
    suffixIcon: trailing,
    isDense: true,
    filled: true,
    fillColor: palette.selection,
    border: pill,
    enabledBorder: pill,
    focusedBorder: pill.copyWith(
      borderSide: BorderSide(color: palette.accent.withValues(alpha: .72)),
    ),
  );
}

class CinemaSearchPrompt extends StatelessWidget {
  const CinemaSearchPrompt(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = CinemaGlassPalette.of(context).muted;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search_rounded,
              color: muted.withValues(alpha: .6), size: 66),
          const SizedBox(height: 12),
          Text(text,
              textAlign: TextAlign.center, style: TextStyle(color: muted)),
        ],
      ),
    );
  }
}

class CinemaSettingsGroup extends StatelessWidget {
  const CinemaSettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 56,
                  endIndent: 16,
                  color: palette.foreground.withValues(alpha: .07),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class CinemaSettingsGlyph extends StatelessWidget {
  const CinemaSettingsGlyph(this.icon, this.color, {super.key});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: 27,
        height: 27,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 17),
      );
}

class CinemaGlassDialog extends StatelessWidget {
  const CinemaGlassDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.spaciousForm = false,
    this.formWidth,
    this.blur = true,
  });

  final Widget title, content;
  final List<Widget> actions;
  final bool spaciousForm;
  final double? formWidth;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      constraints: spaciousForm
          ? BoxConstraints(minWidth: 360, maxWidth: formWidth ?? 460)
          : const BoxConstraints(minWidth: 280, maxWidth: 480),
      insetPadding: EdgeInsets.symmetric(
        horizontal: spaciousForm ? 18 : 24,
        vertical: 16,
      ),
      child: CinemaGlassPane(
        blur: blur,
        panel: true,
        radius: 26,
        child: SingleChildScrollView(
          padding: spaciousForm
              ? const EdgeInsets.fromLTRB(22, 24, 22, 18)
              : const EdgeInsets.fromLTRB(22, 20, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                namesRoute: true,
                header: true,
                child: DefaultTextStyle(
                  style: spaciousForm
                      ? text.headlineSmall!
                          .copyWith(fontWeight: FontWeight.w600)
                      : text.headlineSmall!,
                  child: title,
                ),
              ),
              SizedBox(height: spaciousForm ? 20 : 12),
              DefaultTextStyle(style: text.bodyMedium!, child: content),
              SizedBox(height: spaciousForm ? 20 : 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

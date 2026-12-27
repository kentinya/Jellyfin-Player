import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

/// Snapshot the actual tapped control before opening a route. The controls
/// can auto-hide while the panel is open, so do not look up their context then.
class MobilePlayerAnchor {
  const MobilePlayerAnchor._(this.rect, this.viewport);

  final Rect rect;
  final Size viewport;

  static MobilePlayerAnchor? capture(BuildContext context) {
    final button = context.findRenderObject();
    final overlay = Navigator.of(context, rootNavigator: true)
        .overlay
        ?.context
        .findRenderObject();
    if (button is! RenderBox ||
        overlay is! RenderBox ||
        !button.attached ||
        !overlay.attached ||
        !button.hasSize ||
        !overlay.hasSize ||
        overlay.size.isEmpty) {
      return null;
    }
    return MobilePlayerAnchor._(
      Rect.fromPoints(
        overlay.globalToLocal(button.localToGlobal(Offset.zero)),
        overlay.globalToLocal(
            button.localToGlobal(button.size.bottomRight(Offset.zero))),
      ),
      overlay.size,
    );
  }

  // If the device rotates or the window resizes, the old control position
  // is no longer meaningful. Use the safe unanchored layout in that case.
  bool fits(Size size) =>
      viewport == size && !rect.isEmpty && (Offset.zero & size).overlaps(rect);

  Widget place(BuildContext context, BoxConstraints constraints, Widget child,
      {required double maxWidth, required double maxHeight}) {
    final size = constraints.biggest;
    final safe = MediaQuery.viewPaddingOf(context);
    final xMin = safe.left + 12;
    final xMax = math.max(xMin, size.width - safe.right - 12);
    final yMin = safe.top + 10;
    final yMax = math.max(yMin, size.height - safe.bottom - 10);
    final width = math.min(maxWidth, xMax - xMin);
    // Reserve room for the seek bar just above the button row.
    final above = (rect.top - 38).clamp(yMin, yMax);
    final below = (rect.bottom + 8).clamp(yMin, yMax);
    final aboveRoom = above - yMin;
    final belowRoom = yMax - below;
    final openAbove = aboveRoom >= maxHeight || aboveRoom >= belowRoom;
    return Stack(children: [
      Positioned(
        left: (rect.right + 8 - width).clamp(xMin, xMax - width),
        top: openAbove ? null : below,
        bottom: openAbove ? size.height - above : null,
        width: width,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.min(maxHeight, openAbove ? aboveRoom : belowRoom),
          ),
          child: child,
        ),
      ),
    ]);
  }
}

bool _sideLayout(Size size) => size.width >= 720 || size.width > size.height;

/// Uses a bounded, undimmed overlay so controls never become a full-screen menu.
Future<T?> showMobilePlayerOverlay<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double heightFactor = .83,
  double sideWidth = 334,
  double? phoneWidth,
  double? maxHeight,
  MobilePlayerAnchor? anchor,
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 150),
    transitionBuilder: (_, animation, __, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (route, _, __) => LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final side = _sideLayout(size);
        final child = Builder(builder: builder);
        final height = math.min(
            size.height * (side ? heightFactor : heightFactor.clamp(0, .74)),
            maxHeight ?? double.infinity);
        if (anchor != null && anchor.fits(size)) {
          return anchor.place(
            context,
            constraints,
            child,
            maxWidth: side ? sideWidth : phoneWidth ?? sideWidth,
            maxHeight: height,
          );
        }
        return SafeArea(
          minimum: const EdgeInsets.all(14),
          child: Padding(
            padding: side
                ? const EdgeInsets.only(right: 6)
                : const EdgeInsets.only(bottom: 6),
            child: Align(
              alignment: side ? Alignment.centerRight : Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: side ? sideWidth : phoneWidth ?? 430,
                  maxHeight: height,
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    ),
  );
}

class MobilePlayerGlass extends StatelessWidget {
  const MobilePlayerGlass({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    const radius = BorderRadius.all(Radius.circular(17));
    final card = Material(
      color: highContrast
          ? palette.surface
          : palette.surface.withValues(alpha: palette.isDark ? .78 : .84),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: highContrast ? palette.muted : palette.edge),
      ),
      child: child,
    );
    return ClipRRect(
      borderRadius: radius,
      child: highContrast
          ? card
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: card,
            ),
    );
  }
}

Future<T?> showMobilePlayerPanel<T>(
  BuildContext context, {
  required String title,
  required IconData icon,
  required WidgetBuilder builder,
  double heightFactor = .83,
  double sideWidth = 334,
  double? phoneWidth,
  double? maxHeight,
  MobilePlayerAnchor? anchor,
}) =>
    showMobilePlayerOverlay<T>(
      context,
      heightFactor: heightFactor,
      sideWidth: sideWidth,
      phoneWidth: phoneWidth,
      maxHeight: maxHeight,
      anchor: anchor,
      builder: (sheet) {
        final size = MediaQuery.sizeOf(sheet);
        final palette = CinemaGlassPalette.of(sheet);
        final side = _sideLayout(size);
        return MobilePlayerGlass(
          child: Column(
            key: ValueKey(side
                ? 'mobile-player-side-panel'
                : 'mobile-player-bottom-panel'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 2, 3, 0),
                child: Row(children: [
                  Icon(icon, size: 18, color: palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    tooltip: '关闭面板',
                    onPressed: () => Navigator.pop(sheet),
                    icon: Icon(Icons.close_rounded,
                        size: 19, color: palette.muted),
                  ),
                ]),
              ),
              Flexible(child: Builder(builder: builder)),
            ],
          ),
        );
      },
    );

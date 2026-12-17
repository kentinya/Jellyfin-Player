import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Snapshot the actual tapped control before opening a route. The controls
/// can auto-hide while the panel is open, so do not look up their context then.
class MobilePlayerAnchor {
  const MobilePlayerAnchor._(this.rect, this.viewport);

  final Rect rect;
  final Size viewport;

  static MobilePlayerAnchor? capture(BuildContext context) {
    final button = context.findRenderObject();
    final overlay = Navigator.of(context, rootNavigator: true)
        .overlay?.context.findRenderObject();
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

  Widget place(BuildContext context, BoxConstraints constraints, Widget child,
      {required double maxWidth, required double maxHeight}) {
    final size = constraints.biggest;
    final safe = MediaQuery.viewPaddingOf(context);
    final xMin = safe.left + 12;
    final xMax = math.max(xMin, size.width - safe.right - 12);
    final yMin = safe.top + 10;
    final yMax = math.max(yMin, size.height - safe.bottom - 10);
    final width = math.min(maxWidth, xMax - xMin);
    final right = rect.right * size.width / viewport.width;
    final top = rect.top * size.height / viewport.height;
    final bottom = rect.bottom * size.height / viewport.height;
    // Reserve space for the seek bar just above the button row.
    final above = (top - 38).clamp(yMin, yMax);
    final below = (bottom + 8).clamp(yMin, yMax);
    final aboveRoom = above - yMin;
    final belowRoom = yMax - below;
    final openAbove = aboveRoom >= math.min(maxHeight, 176) ||
        aboveRoom >= belowRoom;
    return Stack(children: [
      Positioned(
        left: (right + 8 - width).clamp(xMin, xMax - width),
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

/// Uses a bounded, undimmed overlay so controls never become a full-screen menu.
Future<T?> showMobilePlayerOverlay<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double heightFactor = .83,
  double sideWidth = 334,
  MobilePlayerAnchor? anchor,
}) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 150),
      transitionBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (route, _, __) {
        final size = MediaQuery.sizeOf(route);
        final side = size.width >= 720 || size.width > size.height;
        if (side && anchor != null) {
          return LayoutBuilder(builder: (context, constraints) => anchor.place(
                context, constraints, Builder(builder: builder),
                maxWidth: sideWidth,
                maxHeight: constraints.maxHeight * heightFactor,
              ));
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
                  maxWidth: side ? sideWidth : 430,
                  maxHeight: size.height *
                      (side ? heightFactor : heightFactor.clamp(0, .74)),
                ),
                child: Builder(builder: builder),
              ),
            ),
          ),
        );
      },
    );

class MobilePlayerGlass extends StatelessWidget {
  const MobilePlayerGlass({super.key, required this.child});
  final Widget child;

  static const muted = Color(0xffc7cfda);
  static const accent = Color(0xff9adcf0);
  static const rule = Color(0x2bffffff);

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    const radius = BorderRadius.all(Radius.circular(17));
    final card = Theme(
      data: Theme.of(context).copyWith(
        colorScheme: const ColorScheme.dark(
          primary: accent,
          onPrimary: Color(0xff112127),
          onSurface: Colors.white,
          onSurfaceVariant: muted,
          surface: Color(0xff131821),
        ),
      ),
      child: Material(
        color: highContrast ? const Color(0xff131821) : const Color(0xcb131821),
        borderRadius: radius,
        child: child,
      ),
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
  MobilePlayerAnchor? anchor,
}) =>
    showMobilePlayerOverlay<T>(
      context,
      heightFactor: heightFactor,
      anchor: anchor,
      builder: (sheet) {
        final size = MediaQuery.sizeOf(sheet);
        final side = size.width >= 720 || size.width > size.height;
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
                  Icon(icon, size: 18, color: MobilePlayerGlass.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    tooltip: '关闭面板',
                    onPressed: () => Navigator.pop(sheet),
                    icon: const Icon(Icons.close_rounded,
                        size: 19, color: MobilePlayerGlass.muted),
                  ),
                ]),
              ),
              Flexible(child: Builder(builder: builder)),
            ],
          ),
        );
      },
    );

import 'package:flutter/material.dart';

/// Player tools stay near the video rather than pushing a new full-screen page.
Future<T?> showMobilePlayerPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double heightFactor = .78,
}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width < 720 && size.width <= size.height) {
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: heightFactor,
        child: SafeArea(top: false, child: builder(context)),
      ),
    );
  }
  final scheme = Theme.of(context).colorScheme;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    pageBuilder: (context, _, __) => SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Align(
        alignment: Alignment.centerRight,
        child: Material(
          key: const ValueKey('mobile-player-side-panel'),
          color: scheme.surface,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: (size.width * .42).clamp(280, 400).toDouble(),
            height: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: '关闭面板',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
                Expanded(child: Builder(builder: builder)),
              ],
            ),
          ),
        ),
      ),
    ),
    transitionDuration: const Duration(milliseconds: 190),
    transitionBuilder: (_, animation, __, child) => SlideTransition(
      position: animation.drive(
        Tween(begin: const Offset(.12, 0), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
      ),
      child: FadeTransition(opacity: animation, child: child),
    ),
  );
}

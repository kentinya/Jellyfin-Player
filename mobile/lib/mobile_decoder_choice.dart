import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

import 'mobile_startup_plan.dart';

export 'mobile_startup_plan.dart' show MobileDecoderChoice;

class MobileDecoderPicker extends StatelessWidget {
  const MobileDecoderPicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final MobileDecoderChoice? selected;
  final ValueChanged<MobileDecoderChoice>? onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return Semantics(
      label: '视频解码方式',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: highContrast
              ? palette.surface
              : palette.surface.withValues(alpha: palette.isDark ? .68 : .72),
          borderRadius: BorderRadius.circular(24),
          border:
              Border.all(color: highContrast ? palette.muted : palette.edge),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            key: const ValueKey('video-header-decoder'),
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final choice in MobileDecoderChoice.values)
                Semantics(
                  selected: choice == selected,
                  child: TextButton(
                    key: ValueKey('mobile-decoder-${choice.name}'),
                    style: TextButton.styleFrom(
                      foregroundColor: choice == selected
                          ? Theme.of(context).colorScheme.onPrimary
                          : palette.foreground,
                      backgroundColor: choice == selected
                          ? (highContrast
                              ? palette.accent
                              : palette.accent.withValues(alpha: .78))
                          : Colors.transparent,
                      minimumSize: const Size(44, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      textStyle: TextStyle(
                        fontSize: 13,
                        fontFamily:
                            Theme.of(context).textTheme.labelLarge?.fontFamily,
                      ),
                    ),
                    onPressed: onSelected == null
                        ? null
                        : () {
                            if (choice != selected) onSelected!(choice);
                          },
                    child: Text(choice.label),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

enum MobileDecoderChoice {
  hardware('硬解'),
  software('软解');

  const MobileDecoderChoice(this.label);
  final String label;
}

class MobileDecoderPicker extends StatelessWidget {
  const MobileDecoderPicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final MobileDecoderChoice selected;
  final ValueChanged<MobileDecoderChoice>? onSelected;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '视频解码方式',
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xC0111925),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0x30F3F5FA)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 9),
                  child: Icon(
                    Icons.memory_rounded,
                    color: Color(0xFFB8C2D3),
                    size: 16,
                  ),
                ),
                for (final choice in MobileDecoderChoice.values)
                  Semantics(
                    selected: choice == selected,
                    child: TextButton(
                      key: ValueKey('mobile-decoder-${choice.name}'),
                      style: TextButton.styleFrom(
                        foregroundColor: choice == selected
                            ? const Color(0xFF10223B)
                            : const Color(0xFFF3F5FA),
                        backgroundColor: choice == selected
                            ? const Color(0xFFA8CDFF)
                            : Colors.transparent,
                        minimumSize: const Size(48, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: TextStyle(
                          fontSize: 13,
                          fontFamily: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.fontFamily,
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

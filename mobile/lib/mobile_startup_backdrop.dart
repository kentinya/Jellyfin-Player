import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// A quiet cover for the initial wait. It never gates player initialization,
/// intercepts touches, or reappears over frames during rebuffering.
class MobileStartupBackdrop extends StatelessWidget {
  const MobileStartupBackdrop({super.key, required this.artwork});

  final Widget artwork;

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xff090d15)),
              if (!highContrast)
                Opacity(
                  opacity: .50,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: Transform.scale(scale: 1.12, child: artwork),
                  ),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xdc06080d),
                      Color(0x39060910),
                      Color(0xf007090e),
                    ],
                    stops: [0, .46, 1],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

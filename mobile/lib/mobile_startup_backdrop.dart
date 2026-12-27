import 'package:flutter/material.dart';

/// Keep the same color as the route and the letterbox until the first frame.
/// A late-loading image here would briefly change the entire screen again.
class MobileStartupBackdrop extends StatelessWidget {
  const MobileStartupBackdrop({super.key});

  @override
  Widget build(BuildContext context) =>
      const IgnorePointer(child: ColoredBox(color: Colors.black));
}

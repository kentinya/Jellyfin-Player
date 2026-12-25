import 'package:flutter/material.dart';

import 'cinema_palette.dart';

/// A full desktop route for a list of destinations or one settings form.
class DesktopMenuPage extends StatelessWidget {
  const DesktopMenuPage({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CinemaPalette.libraryCanvas,
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: children,
              ),
            ),
          ),
        ),
      );
}

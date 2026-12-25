import 'package:flutter/material.dart';

/// Full-screen Android menus keep a readable column on tablets.
class MobileMenuPage extends StatelessWidget {
  const MobileMenuPage({
    super.key,
    required this.title,
    required this.children,
    this.backgroundColor,
  });

  final String title;
  final List<Widget> children;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: backgroundColor,
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: children,
              ),
            ),
          ),
        ),
      );
}

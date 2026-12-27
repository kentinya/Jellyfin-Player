import 'package:flutter/material.dart';

import 'cinema_appearance.dart';
import 'cinema_glass.dart';

/// Readable desktop settings, either as a main tab or a settings subpage.
class DesktopMenuPage extends StatelessWidget {
  const DesktopMenuPage({
    super.key,
    required this.title,
    required this.children,
    this.embedded = false,
  });

  final String title;
  final List<Widget> children;
  final bool embedded;

  @override
  Widget build(BuildContext context) => CinemaThemed(
        child: Builder(
            builder: (context) => Scaffold(
                  appBar: cinemaPageBar(context, title,
                      embedded: embedded, compact: true),
                  body: CinemaGlassCanvas(
                    child: SafeArea(
                      top: false,
                      bottom: false,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: ListView(
                            primary: embedded ? false : null,
                            padding: EdgeInsets.fromLTRB(20, 20, 20,
                                20 + MediaQuery.paddingOf(context).bottom),
                            children: children,
                          ),
                        ),
                      ),
                    ),
                  ),
                )),
      );
}

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

/// Android settings menus keep a readable column on tablets.
class MobileMenuPage extends StatelessWidget {
  const MobileMenuPage({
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
                      embedded: embedded, compact: embedded),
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
                            padding: EdgeInsets.fromLTRB(18, 10, 18,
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

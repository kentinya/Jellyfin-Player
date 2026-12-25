import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import 'cinema_palette.dart';
import 'jellyfin_api.dart';

/// The same visual language, with different card density and proportions.
enum CinemaBrowseLayout {
  desktop(24, 14, 18, 428),
  tablet(20, 12, 17, 400),
  phone(14, 10, 16, 360);

  const CinemaBrowseLayout(
      this.inset, this.gap, this.headingSize, this.dockWidth);

  final double inset, gap, headingSize, dockWidth;

  static CinemaBrowseLayout android(Size window) =>
      window.shortestSide >= 600 ? tablet : phone;

  static bool androidUsesDetailPane(Size window) =>
      android(window) == tablet && window.width >= 900;

  double heroHeight(double width, double height) => switch (this) {
        desktop => (height * .62).clamp(282.0, 540.0),
        tablet => (width * .49).clamp(280.0, math.max(280.0, height * .70)),
        phone => width < height
            ? (width * 1.25).clamp(254.0, math.max(254.0, height * .70))
            : (height * .66).clamp(160.0, 360.0),
      };

  double cardWidth(double width, {required bool wide}) => switch (this) {
        desktop => wide
            ? (width * .186).clamp(176.0, 320.0)
            : (width * .096).clamp(108.0, 166.0),
        tablet => wide
            ? (width * .23).clamp(156.0, 254.0)
            : (width * .126).clamp(96.0, 146.0),
        phone => wide
            ? (width * .53).clamp(140.0, 230.0)
            : (width * .30).clamp(84.0, 125.0),
      };
}

class CinemaDock extends StatelessWidget {
  const CinemaDock({
    super.key,
    required this.layout,
    required this.selected,
    required this.onHome,
    required this.onLibraries,
    required this.onSettings,
    required this.onSearch,
    this.homeKey,
    this.librariesKey,
  });

  final CinemaBrowseLayout layout;
  final int selected;
  final VoidCallback onHome, onLibraries, onSettings, onSearch;
  final Key? homeKey, librariesKey;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        minimum: EdgeInsets.fromLTRB(layout.inset, 5, layout.inset, 10),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: layout.dockWidth),
            child: Material(
              color: const Color(0xFF48525C),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(34),
                side: const BorderSide(color: Color(0xFF6A747E)),
              ),
              elevation: 6,
              shadowColor: Colors.black54,
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(children: [
                  _entry(
                      0, '首页', Icons.movie_creation_outlined, onHome, homeKey),
                  _entry(1, '资源库', Icons.video_library_outlined, onLibraries,
                      librariesKey),
                  _entry(2, '设置', Icons.settings_outlined, onSettings),
                  _entry(3, '搜索', Icons.search_rounded, onSearch),
                ]),
              ),
            ),
          ),
        ),
      );

  Widget _entry(int index, String label, IconData icon, VoidCallback action,
      [Key? key]) {
    final active = index == selected;
    final color = active ? CinemaPalette.libraryAccent : Colors.white;
    return Expanded(
      child: Semantics(
        selected: active,
        button: true,
        child: Ink(
          decoration: BoxDecoration(
            color: active ? const Color(0xFF344657) : null,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Tooltip(
            message: label,
            child: InkWell(
              key: key,
              onTap: action,
              borderRadius: BorderRadius.circular(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 21, color: color),
                      const SizedBox(height: 2),
                      Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: color,
                              fontSize: 11,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

ScrollBehavior cinemaHorizontalScroll(BuildContext context) {
  final behavior = ScrollConfiguration.of(context);
  return behavior.copyWith(dragDevices: {
    ...behavior.dragDevices,
    PointerDeviceKind.mouse,
  });
}

class CinemaServerBadge extends StatelessWidget {
  const CinemaServerBadge({
    super.key,
    required this.name,
    required this.onPressed,
  });

  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: const Color(0xD044535F),
          side: const BorderSide(color: Colors.white24),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const CircleAvatar(
            radius: 13,
            backgroundColor: Color(0xFF334A5D),
            foregroundColor: CinemaPalette.libraryAccent,
            child: Icon(Icons.dns_outlined, size: 15),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 3),
          const Icon(Icons.expand_more_rounded, size: 16),
        ]),
      );
}

IconData cinemaLibraryIcon(JellyfinLibrary library) => library.isMusic
    ? Icons.library_music_outlined
    : library.isSeries
        ? Icons.live_tv_rounded
        : library.isMovies
            ? Icons.movie_outlined
            : Icons.video_library_outlined;

class CinemaShelfHeading extends StatelessWidget {
  const CinemaShelfHeading(this.title,
      {super.key, required this.layout, this.count, this.onMore});

  final String title;
  final CinemaBrowseLayout layout;
  final int? count;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: layout.headingSize, fontWeight: FontWeight.w700)),
        ),
        if (onMore != null)
          TextButton(
            onPressed: onMore,
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(count?.toString() ?? '查看全部'),
              const Icon(Icons.chevron_right_rounded, size: 17),
            ]),
          )
        else if (count != null)
          Text('$count', style: const TextStyle(color: Colors.white60)),
      ]);
}

/// Collection art comes from the server's library image, never a bundled poster.
class CinemaLibraryShelf extends StatelessWidget {
  const CinemaLibraryShelf({
    super.key,
    required this.layout,
    required this.libraries,
    required this.artwork,
    required this.onOpen,
    required this.onAll,
  });

  final CinemaBrowseLayout layout;
  final List<JellyfinLibrary> libraries;
  final Widget Function(JellyfinLibrary library, int width) artwork;
  final ValueChanged<JellyfinLibrary> onOpen;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
        final width = layout.cardWidth(size.maxWidth, wide: true);
        final imageWidth =
            (width * MediaQuery.devicePixelRatioOf(context)).ceil();
        return Padding(
          padding: EdgeInsets.only(bottom: layout.gap + 10),
          child: Column(children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: layout.inset),
              child: CinemaShelfHeading('我的媒体',
                  layout: layout, count: libraries.length, onMore: onAll),
            ),
            SizedBox(
              height: width * 9 / 16 + 28,
              child: ScrollConfiguration(
                behavior: cinemaHorizontalScroll(context),
                child: ListView.separated(
                  key: const PageStorageKey('cinema-library-shelf'),
                  padding: EdgeInsets.symmetric(horizontal: layout.inset),
                  scrollDirection: Axis.horizontal,
                  itemCount: libraries.length,
                  separatorBuilder: (_, __) => SizedBox(width: layout.gap),
                  itemBuilder: (context, index) {
                    final library = libraries[index];
                    return SizedBox(
                      width: width,
                      child: InkWell(
                        key: ValueKey('home-library-${library.id}'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onOpen(library),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: AspectRatio(
                                aspectRatio: 16 / 9,
                                child: Stack(fit: StackFit.expand, children: [
                                  artwork(library, imageWidth),
                                  const DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.centerRight,
                                        end: Alignment.centerLeft,
                                        colors: [
                                          Colors.transparent,
                                          Colors.black87
                                        ],
                                      ),
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.all(13),
                                      child: Text(library.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w800,
                                              fontSize:
                                                  layout.headingSize + 2)),
                                    ),
                                  ),
                                ]),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(library.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ]),
        );
      });
}

Widget cinemaLibraryPlaceholder(JellyfinLibrary library) => DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF263644), Color(0xFF485969)],
        ),
      ),
      child: Align(
        alignment: const Alignment(.78, -.12),
        child: Icon(cinemaLibraryIcon(library),
            color: const Color(0x668DA7BF), size: 44),
      ),
    );

class CinemaArtBadge extends StatelessWidget {
  const CinemaArtBadge(this.label,
      {super.key, this.color = const Color(0xC9181C21)});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          child: Text(label,
              style: const TextStyle(
                  color: Colors.white, fontSize: 11, height: 1)),
        ),
      );
}

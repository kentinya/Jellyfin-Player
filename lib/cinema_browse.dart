import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import 'cinema_glass.dart';
import 'jellyfin_api.dart';

/// The same visual language, with different card density and proportions.
enum CinemaBrowseLayout {
  desktop(24, 14, 18, 428),
  tablet(20, 12, 17, 400),
  phone(16, 12, 16, 360);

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
            ? (height * .61).clamp(
                254.0,
                math.max(254.0, width * 1.25 + math.max(0, width - 320) * 1.13),
              )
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
            ? (width * .59).clamp(140.0, 244.0)
            : (width * .30).clamp(84.0, 125.0),
      };
}

enum CinemaTab { home, libraries, settings, search }

/// One route for the four main destinations. Subpages still use the Navigator.
class CinemaTabShell extends StatefulWidget {
  const CinemaTabShell({
    super.key,
    required this.layout,
    required this.selected,
    required this.onSelect,
    required this.page,
    required this.dockKey,
    required this.homeKey,
    required this.librariesKey,
    this.backgroundColor,
  });

  final CinemaBrowseLayout layout;
  final CinemaTab selected;
  final ValueChanged<CinemaTab> onSelect;
  final Widget Function(BuildContext, CinemaTab) page;
  final Key dockKey, homeKey, librariesKey;
  final Color? backgroundColor;

  @override
  State<CinemaTabShell> createState() => _CinemaTabShellState();
}

class _CinemaTabShellState extends State<CinemaTabShell> {
  final _visited = <CinemaTab>{};

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    _visited.add(selected);
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope(
      canPop: selected == CinemaTab.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selected != CinemaTab.home) {
          widget.onSelect(CinemaTab.home);
        }
      },
      child: Scaffold(
        backgroundColor: widget.backgroundColor,
        extendBody: true,
        bottomNavigationBar: keyboardVisible
            ? null
            : CinemaDock(
                key: widget.dockKey,
                layout: widget.layout,
                selected: selected,
                onSelect: widget.onSelect,
                homeKey: widget.homeKey,
                librariesKey: widget.librariesKey,
              ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            for (final tab in CinemaTab.values)
              if (_visited.contains(tab))
                Offstage(
                  key: ValueKey(tab),
                  offstage: tab != selected,
                  child: ExcludeFocus(
                    excluding: tab != selected,
                    child: TickerMode(
                      enabled: tab == selected,
                      child: Builder(
                        builder: (context) => widget.page(context, tab),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class CinemaDock extends StatelessWidget {
  const CinemaDock({
    super.key,
    required this.layout,
    required this.selected,
    required this.onSelect,
    this.homeKey,
    this.librariesKey,
  });

  final CinemaBrowseLayout layout;
  final CinemaTab selected;
  final ValueChanged<CinemaTab> onSelect;
  final Key? homeKey, librariesKey;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        minimum: EdgeInsets.fromLTRB(
          layout.inset,
          5,
          layout.inset,
          layout == CinemaBrowseLayout.desktop
              ? 10
              : math.max(10, MediaQuery.paddingOf(context).bottom) + 12,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: layout.dockWidth),
            child: CinemaGlassPane(
              radius: 34,
              blur: true,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Stack(children: [
                  Positioned.fill(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        widthFactor: 1 / CinemaTab.values.length,
                        // Keep the highlight laid out at a fixed size and
                        // move it during paint instead of relayout.
                        child: TweenAnimationBuilder<double>(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          tween: Tween(end: selected.index.toDouble()),
                          builder: (context, slot, child) =>
                              FractionalTranslation(
                            key: const ValueKey('cinema-dock-highlight'),
                            translation: Offset(
                              Directionality.of(context) == TextDirection.rtl
                                  ? -slot
                                  : slot,
                              0,
                            ),
                            child: child,
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: CinemaGlassPalette.of(context)
                                  .selection
                                  .withValues(alpha: .90),
                              borderRadius: BorderRadius.circular(28),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: Row(children: [
                      _entry(context, CinemaTab.home, '首页',
                          Icons.movie_creation_rounded, homeKey),
                      _entry(context, CinemaTab.libraries, '资源库',
                          Icons.storage_rounded, librariesKey),
                      _entry(context, CinemaTab.settings, '设置',
                          Icons.settings_rounded),
                      _entry(context, CinemaTab.search, '搜索',
                          Icons.search_rounded),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );

  Widget _entry(
      BuildContext context, CinemaTab tab, String label, IconData icon,
      [Key? key]) {
    final active = tab == selected;
    final palette = CinemaGlassPalette.of(context);
    final color = active ? palette.accent : palette.foreground;
    return Expanded(
      child: Semantics(
        selected: active,
        button: true,
        child: Tooltip(
          message: label,
          child: InkWell(
            key: key,
            onTap: () => onSelect(tab),
            borderRadius: BorderRadius.circular(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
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
            style: TextButton.styleFrom(
                foregroundColor: CinemaGlassPalette.of(context).muted),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(count?.toString() ?? '查看全部'),
              const Icon(Icons.chevron_right_rounded, size: 17),
            ]),
          )
        else if (count != null)
          Text('$count',
              style: TextStyle(color: CinemaGlassPalette.of(context).muted)),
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
  });

  final CinemaBrowseLayout layout;
  final List<JellyfinLibrary> libraries;
  final Widget Function(JellyfinLibrary library, int width) artwork;
  final ValueChanged<JellyfinLibrary> onOpen;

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
                  layout: layout, count: libraries.length),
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

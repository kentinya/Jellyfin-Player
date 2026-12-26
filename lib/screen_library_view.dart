import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import 'cinema_browse.dart';
import 'cinema_glass.dart';
import 'cinema_palette.dart';
import 'jellyfin_api.dart';
import 'home_featured_banner.dart';
import 'screen_library_data.dart';

enum MovieShelfFilter {
  all('全部', null),
  unwatched('未看', false),
  watched('已看', true);

  const MovieShelfFilter(this.label, this.played);
  final String label;
  final bool? played;
}

const _movieOrders = {
  VideoLibraryOrder.added: '最近入库',
  VideoLibraryOrder.year: '发行年份',
  VideoLibraryOrder.title: '片名',
};

/// Shared studio styling, with different tasks for home, films, and series.
class ScreenLibraryView extends StatefulWidget {
  const ScreenLibraryView({
    super.key,
    required this.libraries,
    this.selectedLibrary,
    this.homeCache,
    this.homeScrollController,
    this.showLibraryTitle = true,
    required this.api,
    required this.refreshRevision,
    required this.resume,
    required this.upNext,
    required this.onOpen,
    required this.onPlay,
    required this.onNavigate,
    this.warning,
    this.heroHeaderInset = 0,
  });

  final List<JellyfinLibrary> libraries;
  final JellyfinLibrary? selectedLibrary;
  final ScreenLibraryHomeCache? homeCache;
  final ScrollController? homeScrollController;
  final bool showLibraryTitle;
  final JellyfinApi api;
  final int refreshRevision;
  final List<JellyfinItem> resume, upNext;
  final ValueChanged<JellyfinItem> onOpen, onPlay;
  final ValueChanged<String> onNavigate;
  final String? warning;
  final double heroHeaderInset;

  @override
  State<ScreenLibraryView> createState() => _ScreenLibraryViewState();
}

class _ScreenLibraryViewState extends State<ScreenLibraryView> {
  MovieShelfFilter filter = MovieShelfFilter.all;
  VideoLibraryOrder order = VideoLibraryOrder.added;
  static const _left = 24.0;
  static const _pageSize = 48;
  final _homeScrollController = DesktopHomeScrollController();
  String? genre;
  List<JellyfinItem> genres = [];
  bool genreFailed = false;

  final _localHomeCache = ScreenLibraryHomeCache();
  ScreenLibraryHomeCache get _homeCache => widget.homeCache ?? _localHomeCache;
  Future<List<JellyfinItem>>? _watching;
  List<JellyfinLibrary> get _videoLibraries =>
      widget.libraries.where((library) => !library.isMusic).toList();
  List<JellyfinItem> catalog = [];
  int offset = 0;
  int? total;
  bool more = false;
  bool loading = false;
  String? catalogError;
  int _generation = 0;
  int _genreGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadTab();
  }

  @override
  void dispose() {
    _homeScrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ScreenLibraryView old) {
    super.didUpdateWidget(old);
    final selectionChanged =
        old.selectedLibrary?.id != widget.selectedLibrary?.id ||
            old.selectedLibrary?.collectionType !=
                widget.selectedLibrary?.collectionType;
    if (!identical(old.api, widget.api) ||
        old.refreshRevision != widget.refreshRevision) {
      _localHomeCache.clear();
    }
    if (selectionChanged ||
        !identical(old.libraries, widget.libraries) ||
        old.refreshRevision != widget.refreshRevision ||
        !identical(old.api, widget.api)) {
      if (selectionChanged) {
        filter = MovieShelfFilter.all;
        order = VideoLibraryOrder.added;
        genre = null;
        genres = [];
        genreFailed = false;
      }
      ++_generation;
      ++_genreGeneration;
      _loadTab();
    }
  }

  void _loadTab() {
    final library = widget.selectedLibrary;
    _watching = null;
    if (library == null) return;
    if (library.isSeries) _watching = _watchingIn(library.id);
    unawaited(_loadCatalog(reset: true));
    if (library.isMovies) unawaited(_loadGenres());
  }

  Future<List<JellyfinItem>> _watchingIn(String id) async {
    try {
      final result = await Future.wait([
        widget.api.fetchResume(parentId: id),
        widget.api.fetchNextUp(parentId: id),
      ]);
      return buildSeriesWatchShelf(result[0], result[1]);
    } catch (_) {
      return const [];
    }
  }

  Future<List<JellyfinItem>> _recent(JellyfinLibrary library) =>
      _homeCache.recent(library, () => fetchRecentShelf(widget.api, library));

  Future<void> _loadGenres() async {
    final library = widget.selectedLibrary;
    if (library == null || !library.isMovies) return;
    final version = ++_genreGeneration;
    try {
      final result = await widget.api.fetchMovieGenres(parentId: library.id);
      if (mounted && version == _genreGeneration) {
        setState(() {
          genres = result;
          genreFailed = false;
        });
      }
    } catch (_) {
      if (mounted && version == _genreGeneration) {
        setState(() => genreFailed = true);
      }
    }
  }

  Future<void> _loadCatalog({required bool reset}) async {
    final library = widget.selectedLibrary;
    if (library == null || (!reset && (loading || !more))) return;
    final version = ++_generation;
    final isMovie = library.isMovies;
    final start = reset ? 0 : offset;
    setState(() {
      if (reset) {
        offset = 0;
        total = null;
        catalog = [];
        more = false;
      }
      loading = true;
      catalogError = null;
    });
    try {
      final page = await widget.api.fetchVideoLibraryPage(
        kind: library.catalogKind,
        parentId: library.id,
        order: isMovie ? order : VideoLibraryOrder.title,
        startIndex: start,
        limit: _pageSize,
        genreId: isMovie ? genre : null,
        played: isMovie ? filter.played : null,
      );
      if (!mounted || version != _generation) return;
      setState(() {
        final seen = catalog.map((item) => item.id).toSet();
        final fresh = page.items.where((item) => seen.add(item.id)).toList();
        catalog = [...catalog, ...fresh];
        final received = page.receivedCount ?? page.items.length;
        offset = start + received;
        total = page.total ?? total;
        more = received > 0 &&
            (fresh.isNotEmpty || start == 0) &&
            (total != null ? offset < total! : received >= _pageSize);
        loading = false;
      });
    } catch (_) {
      if (!mounted || version != _generation) return;
      setState(() {
        loading = false;
        catalogError = '片库加载失败';
      });
    }
  }

  Widget _block(Widget child) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(_left, 0, _left, 18),
        sliver: SliverToBoxAdapter(child: child),
      );

  @override
  Widget build(BuildContext context) {
    final watching = buildHomeWatchShelves(widget.resume, widget.upNext);
    final continueWatching = watching.resume.take(12).toList();
    final upNext = watching.next.take(12).toList();

    final library = widget.selectedLibrary;
    final videoLibraries = _videoLibraries;
    final behavior = ScrollConfiguration.of(context);
    return CustomScrollView(
      controller: library == null
          ? widget.homeScrollController ?? _homeScrollController
          : null,
      physics: library == null
          ? const _HomeScrollPhysics(parent: AlwaysScrollableScrollPhysics())
          : null,
      scrollBehavior: library == null
          ? behavior.copyWith(dragDevices: {
              ...behavior.dragDevices,
              PointerDeviceKind.mouse,
            })
          : null,
      key: PageStorageKey(
        library == null ? 'screen-home' : 'screen-library-${library.id}',
      ),
      slivers: [
        if (library == null) ...[
          _featuredBanner(continueWatching.firstOrNull ?? upNext.firstOrNull,
              videoLibraries),
          if (widget.libraries.isEmpty) _block(const _Empty('当前账号没有可见的媒体库')),
          if (widget.warning != null)
            _block(
              Text(
                widget.warning!,
                style: TextStyle(color: CinemaGlassPalette.of(context).warning),
              ),
            ),
          if (continueWatching.isNotEmpty)
            _row('继续观看', continueWatching, wide: true, canPlay: true),
          if (upNext.isNotEmpty)
            _row('接下来观看', upNext, wide: true, canPlay: true),
          if (widget.libraries.isNotEmpty)
            SliverToBoxAdapter(
              child: CinemaLibraryShelf(
                layout: CinemaBrowseLayout.desktop,
                libraries: widget.libraries,
                onOpen: (library) => widget.onNavigate(library.id),
                artwork: (library, width) => Image.network(
                  widget.api.imageUrl(library.id, width: width).toString(),
                  headers: widget.api.mediaHeaders,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, __, ___) =>
                      cinemaLibraryPlaceholder(library),
                ),
              ),
            ),
          SliverList.builder(
            itemCount: videoLibraries.length,
            itemBuilder: (context, index) =>
                _recentShelf(videoLibraries[index]),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
          ),
        ] else ...[
          if (_watching case final future?)
            SliverToBoxAdapter(
              child: FutureBuilder<List<JellyfinItem>>(
                future: future,
                builder: (context, snapshot) {
                  final items = snapshot.data ?? const [];
                  return items.isEmpty
                      ? const SizedBox.shrink()
                      : _shelf(
                          '接下来追',
                          items.take(12).toList(),
                          wide: true,
                          canPlay: true,
                        );
                },
              ),
            ),
          if (widget.showLibraryTitle)
            _block(
              _ShelfTitle(
                library.name,
                detail: library.isMovies ? null : _catalogCount,
              ),
            )
          else ...[
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            if (_catalogCount case final count? when !library.isMovies)
              _block(Text(count,
                  style:
                      TextStyle(color: CinemaGlassPalette.of(context).muted))),
          ],
          if (library.isMovies) _block(_movieOptions()),
          ..._catalogSlivers(wide: library.isSeries),
        ],
      ],
    );
  }

  Widget _featuredBanner(
    JellyfinItem? resume,
    List<JellyfinLibrary> libraries,
  ) =>
      SliverToBoxAdapter(
        child: FutureBuilder<List<JellyfinItem>>(
          key: ValueKey(libraries.firstOrNull?.id),
          future: libraries.isEmpty ? null : _recent(libraries.first),
          builder: (context, first) => FutureBuilder<List<JellyfinItem>>(
            key: ValueKey(libraries.length < 2 ? null : libraries[1].id),
            future: libraries.length < 2 ? null : _recent(libraries[1]),
            builder: (context, second) {
              final seen = <String>{};
              final items = [
                if (resume != null) resume,
                ...(first.data ?? const <JellyfinItem>[]).take(
                  libraries.length < 2 ? 5 : 3,
                ),
                ...(second.data ?? const <JellyfinItem>[]).take(2),
              ]
                  .where(
                    (item) => seen.add(
                      item.seriesId?.isNotEmpty == true
                          ? item.seriesId!
                          : item.id,
                    ),
                  )
                  .take(5)
                  .toList();
              if (items.isEmpty) {
                return SizedBox(height: widget.heroHeaderInset);
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: RepaintBoundary(
                  child: HomeFeaturedBanner(
                    api: widget.api,
                    items: items,
                    quickPlayId: resume?.id,
                    onOpen: widget.onOpen,
                    onPlay: widget.onPlay,
                  ),
                ),
              );
            },
          ),
        ),
      );

  String? get _catalogCount => total == null ? null : '$total 部';

  Widget _movieOptions() => Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final option in MovieShelfFilter.values)
            ChoiceChip(
              label: Text(option.label),
              selected: filter == option,
              showCheckmark: false,
              side: BorderSide.none,
              backgroundColor: CinemaPalette.librarySidebar,
              selectedColor: CinemaPalette.librarySelection,
              labelStyle: TextStyle(
                color: filter == option
                    ? CinemaPalette.libraryAccent
                    : Colors.white70,
                fontWeight:
                    filter == option ? FontWeight.w600 : FontWeight.normal,
              ),
              onSelected: (_) {
                if (filter == option) return;
                filter = option;
                unawaited(_loadCatalog(reset: true));
              },
            ),
          const SizedBox(width: 4),
          PopupMenuButton<VideoLibraryOrder>(
            tooltip: '电影排序',
            initialValue: order,
            onSelected: (value) {
              if (order == value) return;
              order = value;
              unawaited(_loadCatalog(reset: true));
            },
            itemBuilder: (_) => [
              for (final option in _movieOrders.entries)
                PopupMenuItem(value: option.key, child: Text(option.value)),
            ],
            child: _menuLabel(Icons.sort_rounded, _movieOrders[order]!),
          ),
          if (genres.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: '电影类型',
              initialValue: genre ?? '',
              onSelected: (value) {
                final next = value.isEmpty ? null : value;
                if (genre == next) return;
                genre = next;
                unawaited(_loadCatalog(reset: true));
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: '', child: Text('所有类型')),
                for (final item in genres)
                  PopupMenuItem(value: item.id, child: Text(item.name)),
              ],
              child: _menuLabel(
                Icons.tune_rounded,
                genres.where((item) => item.id == genre).firstOrNull?.name ??
                    '所有类型',
              ),
            )
          else if (genreFailed)
            TextButton(onPressed: _loadGenres, child: const Text('重试加载类型')),
          if (_catalogCount case final count?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                count,
                style: TextStyle(color: CinemaGlassPalette.of(context).muted),
              ),
            ),
        ],
      );

  Widget _menuLabel(IconData icon, String name) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      );

  List<Widget> _catalogSlivers({required bool wide}) => [
        if (catalog.isNotEmpty) _grid(catalog, wide: wide),
        if (loading)
          _block(
            const Center(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: CircularProgressIndicator(),
              ),
            ),
          )
        else if (catalogError != null)
          _block(
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _loadCatalog(reset: catalog.isEmpty),
                icon: const Icon(Icons.refresh),
                label: const Text('片库加载失败，重试'),
              ),
            ),
          )
        else if (catalog.isEmpty)
          _block(const _Empty('这个媒体库暂无可浏览的内容'))
        else if (more)
          _block(
            Center(
              child: TextButton.icon(
                onPressed: () => _loadCatalog(reset: false),
                icon: const Icon(Icons.expand_more),
                label: const Text('加载更多'),
              ),
            ),
          ),
      ];

  Widget _recentShelf(JellyfinLibrary library) {
    final title = library.name;
    void open() => widget.onNavigate(library.id);
    return FutureBuilder<List<JellyfinItem>>(
      future: _recent(library),
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        if (loading ||
            (!snapshot.hasError && snapshot.data?.isNotEmpty == true)) {
          return _shelf(
            title,
            loading ? null : snapshot.data,
            onAll: open,
            newEpisodes: library.isSeries,
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(_left, 0, _left, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CinemaShelfHeading(title,
                  key: ValueKey('desktop-shelf-title-$title'),
                  layout: CinemaBrowseLayout.desktop,
                  onMore: open),
              if (snapshot.hasError)
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _homeCache.invalidate(library.id)),
                  icon: const Icon(Icons.refresh),
                  label: const Text('加载失败，重试'),
                )
              else
                const _Empty('暂无最近入库内容'),
            ],
          ),
        );
      },
    );
  }

  Widget _row(
    String title,
    List<JellyfinItem> items, {
    bool wide = false,
    bool canPlay = false,
  }) =>
      SliverToBoxAdapter(
        child: _shelf(title, items, wide: wide, canPlay: canPlay),
      );

  Widget _shelf(
    String title,
    List<JellyfinItem>? items, {
    bool wide = false,
    bool canPlay = false,
    VoidCallback? onAll,
    bool newEpisodes = false,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(_left, 0, _left, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CinemaShelfHeading(title,
                key: ValueKey('desktop-shelf-title-$title'),
                layout: CinemaBrowseLayout.desktop,
                count: canPlay ? items?.length : null,
                onMore: onAll),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, size) {
                final width = CinemaBrowseLayout.desktop
                    .cardWidth(size.maxWidth + 2 * _left, wide: wide);
                final pixelRatio = MediaQuery.devicePixelRatioOf(context);
                // Reuse nearby thumbnail sizes when the window is resized.
                final imageWidth = (width * pixelRatio / 64).ceil() * 64;
                final height = width / (wide ? 16 / 9 : 2 / 3) + 50;
                if (items == null) {
                  return SizedBox(
                    height: height,
                    child: const Align(
                      alignment: Alignment.topCenter,
                      child: LinearProgressIndicator(
                        value: 0,
                        minHeight: 2,
                        semanticsLabel: '正在加载最近入库',
                      ),
                    ),
                  );
                }
                return SizedBox(
                  height: height,
                  child: ScrollConfiguration(
                    behavior: cinemaHorizontalScroll(context),
                    child: ListView.separated(
                      key: PageStorageKey(
                          'shelf-${widget.selectedLibrary?.id ?? 'home'}-$title'),
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (_, index) => SizedBox(
                        width: width,
                        child: _tile(
                          items[index],
                          wide: wide,
                          imageWidth: imageWidth,
                          canPlay: canPlay,
                          newEpisode: newEpisodes,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      );

  Widget _grid(List<JellyfinItem> items, {required bool wide}) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(_left, 0, _left, 28),
        sliver: SliverLayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.crossAxisExtent;
            final columns = (width / (wide ? 245 : 146)).floor().clamp(
                  1,
                  wide ? 5 : 9,
                );
            final tileWidth = (width - 14 * (columns - 1)) / columns;
            return SliverGrid.builder(
              itemCount: items.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 14,
                mainAxisSpacing: 17,
                mainAxisExtent:
                    tileWidth / (wide ? 16 / 9 : 2 / 3) + (wide ? 50 : 46),
              ),
              itemBuilder: (_, index) => _tile(items[index], wide: wide),
            );
          },
        ),
      );

  Widget _tile(
    JellyfinItem item, {
    required bool wide,
    int? imageWidth,
    bool canPlay = false,
    bool newEpisode = false,
  }) =>
      _ShelfTile(
        key: ValueKey(item.id),
        item: item,
        api: widget.api,
        wide: wide,
        imageWidth: imageWidth,
        newEpisode: newEpisode,
        onOpen: () => widget.onOpen(item),
        onPlay: canPlay ? () => widget.onPlay(item) : null,
      );
}

class DesktopHomeScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) =>
      _HomeScrollPosition(
        physics: physics,
        context: context,
        oldPosition: oldPosition,
      );
}

class _HomeScrollPosition extends ScrollPositionWithSingleContext {
  _HomeScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  ScrollActivity? _wheelActivity;
  double _wheelTarget = 0;

  @override
  void pointerScroll(double delta) {
    final media =
        context.storageContext.getInheritedWidgetOfExactType<MediaQuery>();
    // Leave precise input, large jumps and reduced-motion scrolling immediate.
    if (delta.abs() < 40 ||
        delta.abs() >= 240 ||
        media?.data.disableAnimations == true) {
      super.pointerScroll(delta);
      return;
    }

    final queued =
        identical(activity, _wheelActivity) ? _wheelTarget - pixels : 0;
    final base = queued * delta > 0 ? _wheelTarget : pixels;
    final target = (base + delta).clamp(minScrollExtent, maxScrollExtent);
    if (queued != 0 && target == _wheelTarget) return;
    if (target == pixels) {
      goIdle();
      return;
    }
    updateUserScrollDirection(
      target < pixels ? ScrollDirection.forward : ScrollDirection.reverse,
    );
    unawaited(animateTo(
      target,
      duration: const Duration(milliseconds: 72),
      curve: Curves.easeOutQuad,
    ));
    _wheelTarget = target;
    _wheelActivity = activity;
  }
}

class _HomeScrollPhysics extends ClampingScrollPhysics {
  const _HomeScrollPhysics({super.parent});

  @override
  _HomeScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _HomeScrollPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    // A fast scroll can reach an estimated extent before the lazy shelves
    // have been laid out. Correct the offset before painting the new bounds.
    return newPosition.pixels.clamp(
      newPosition.minScrollExtent,
      newPosition.maxScrollExtent,
    );
  }
}

class _ShelfTitle extends StatelessWidget {
  const _ShelfTitle(this.title, {this.detail});
  final String title;
  final String? detail;
  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
          ),
          if (detail != null)
            Text(detail!,
                style: TextStyle(color: CinemaGlassPalette.of(context).muted)),
        ],
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(26),
        decoration: BoxDecoration(
          color: CinemaGlassPalette.of(context).surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(label,
            style: TextStyle(color: CinemaGlassPalette.of(context).muted)),
      );
}

class _ShelfTile extends StatelessWidget {
  const _ShelfTile({
    super.key,
    required this.item,
    required this.api,
    required this.wide,
    required this.onOpen,
    this.imageWidth,
    this.newEpisode = false,
    this.onPlay,
  });
  final JellyfinItem item;
  final JellyfinApi api;
  final bool wide;
  final int? imageWidth;
  final bool newEpisode;
  final VoidCallback onOpen;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final showEpisode =
        item.type == 'Episode' && item.seriesName?.isNotEmpty == true;
    final title = showEpisode ? item.seriesName! : item.name;
    final details = <String>[
      if (item.type == 'Episode')
        episodeShelfDetail(item, prefix: newEpisode ? '新入库' : null),
      if (item.year != null && item.type != 'Episode') '${item.year}',
      if (wide && item.played && item.type == 'Movie') '已看',
    ];
    final progress = item.hasResume && (item.runTimeTicks ?? 0) > 0
        ? (item.playbackPositionTicks / item.runTimeTicks!).clamp(0.0, 1.0)
        : null;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onOpen,
        hoverDuration: imageWidth == null ? null : Duration.zero,
        hoverColor: CinemaPalette.libraryAccent.withValues(alpha: .10),
        focusColor: CinemaPalette.libraryAccent.withValues(alpha: .18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (wide)
                      _image(
                        api.backdropUrl(
                          item.seriesId ?? item.id,
                          width: imageWidth ?? 640,
                        ),
                        fallback: _poster,
                      )
                    else
                      _poster(),
                    if (item.played)
                      const Positioned(
                        right: 7,
                        top: 7,
                        child: CinemaArtBadge('✓', color: Color(0xDD28744D)),
                      ),
                    if (item.communityRating case final rating?
                        when onPlay == null)
                      Positioned(
                        right: 7,
                        bottom: 7,
                        child: CinemaArtBadge(rating.toStringAsFixed(1)),
                      ),
                    if (onPlay != null)
                      Positioned(
                        right: 8,
                        bottom: 9,
                        child: IconButton.filled(
                          tooltip: item.hasResume ? '继续播放 $title' : '播放 $title',
                          onPressed: onPlay,
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xD9151720),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.play_arrow_rounded),
                        ),
                      ),
                    if (progress != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          color: CinemaPalette.libraryAccent,
                          backgroundColor: Colors.black54,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (details.isNotEmpty)
              Text(
                details.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: CinemaGlassPalette.of(context).muted,
                  fontSize: 12,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _poster() => _image(
      api.imageUrl(item.seriesId?.isNotEmpty == true ? item.seriesId! : item.id,
          width: imageWidth ?? 450),
      fallback: _missing);

  Widget _image(Uri url, {required Widget Function() fallback}) =>
      Image.network(
        url.toString(),
        headers: api.mediaHeaders,
        cacheWidth: imageWidth,
        filterQuality:
            imageWidth == null ? FilterQuality.medium : FilterQuality.low,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, __, ___) => fallback(),
      );

  Widget _missing() => ColoredBox(
        color: CinemaPalette.panel,
        child: Center(
          child: Icon(
            wide ? Icons.tv_rounded : Icons.movie_outlined,
            color: Colors.white30,
          ),
        ),
      );
}

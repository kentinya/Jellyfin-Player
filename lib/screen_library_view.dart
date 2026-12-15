import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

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
    required this.tab,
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

  final int tab;
  final JellyfinApi api;
  final int refreshRevision;
  final List<JellyfinItem> resume, upNext;
  final ValueChanged<JellyfinItem> onOpen, onPlay;
  final ValueChanged<int> onNavigate;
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
  String? genre;
  List<JellyfinItem> genres = [];
  bool genreFailed = false;

  Future<List<JellyfinItem>>? recentMovies;
  Future<List<JellyfinItem>>? recentEpisodes;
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
  void didUpdateWidget(ScreenLibraryView old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab ||
        old.refreshRevision != widget.refreshRevision ||
        !identical(old.api, widget.api)) {
      ++_generation;
      ++_genreGeneration;
      _loadTab();
    }
  }

  void _loadTab() {
    if (widget.tab == 0) {
      recentMovies = _recent(VideoLibraryKind.movie);
      recentEpisodes = _recent(VideoLibraryKind.episode);
    } else {
      unawaited(_loadCatalog(reset: true));
      if (widget.tab == 1) unawaited(_loadGenres());
    }
  }

  Future<List<JellyfinItem>> _recent(VideoLibraryKind kind) async {
    final page = await widget.api.fetchVideoLibraryPage(
      kind: kind,
      order: VideoLibraryOrder.added,
      limit: kind == VideoLibraryKind.movie ? 12 : 60,
      count: false,
    );
    return kind == VideoLibraryKind.episode
        ? groupRecentEpisodes(page.items).take(12).toList()
        : page.items;
  }

  Future<void> _loadGenres() async {
    final version = ++_genreGeneration;
    try {
      final result = await widget.api.fetchMovieGenres();
      if (mounted && version == _genreGeneration && widget.tab == 1) {
        setState(() {
          genres = result;
          genreFailed = false;
        });
      }
    } catch (_) {
      if (mounted && version == _genreGeneration && widget.tab == 1) {
        setState(() => genreFailed = true);
      }
    }
  }

  Future<void> _loadCatalog({required bool reset}) async {
    if (widget.tab == 0 || (!reset && (loading || !more))) return;
    final version = ++_generation;
    final isMovie = widget.tab == 1;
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
        kind: isMovie ? VideoLibraryKind.movie : VideoLibraryKind.series,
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
    final watching = buildSeriesWatchShelf(widget.resume, widget.upNext);
    final resumedMovies = widget.resume
        .where((item) => item.type == 'Movie' && !item.played)
        .toList();
    final continueWatching = [...resumedMovies, ...watching].take(12).toList();

    return CustomScrollView(
      key: PageStorageKey('screen-library-${widget.tab}'),
      slivers: [
        if (widget.tab == 0) ...[
          _featuredBanner(continueWatching.firstOrNull),
          if (widget.warning != null)
            _block(
              Text(
                widget.warning!,
                style: const TextStyle(color: Colors.amber),
              ),
            ),
          if (continueWatching.isNotEmpty)
            _row('继续观看', continueWatching, wide: true, canPlay: true),
          _recentShelf(
            '最近入库 · 电影',
            recentMovies,
            onAll: () => widget.onNavigate(1),
          ),
          _recentShelf(
            '最近入库 · 剧集',
            recentEpisodes,
            wide: true,
            onAll: () => widget.onNavigate(2),
            newEpisodes: true,
          ),
        ] else if (widget.tab == 1) ...[
          _block(const _ShelfTitle('电影库')),
          _block(_movieOptions()),
          ..._catalogSlivers(wide: false),
        ] else ...[
          if (watching.isNotEmpty)
            _row('接下来追', watching.take(12).toList(), wide: true, canPlay: true),
          _block(_ShelfTitle('剧集目录', detail: _catalogCount)),
          ..._catalogSlivers(wide: true),
        ],
      ],
    );
  }

  Widget _featuredBanner(JellyfinItem? resume) => SliverToBoxAdapter(
        child: FutureBuilder<List<JellyfinItem>>(
          future: recentMovies,
          builder: (context, movies) => FutureBuilder<List<JellyfinItem>>(
            future: recentEpisodes,
            builder: (context, episodes) {
              final seen = <String>{};
              final items = [
                if (resume != null) resume,
                ...(movies.data ?? const <JellyfinItem>[]).take(3),
                ...(episodes.data ?? const <JellyfinItem>[]).take(2),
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
                child: HomeFeaturedBanner(
                  api: widget.api,
                  items: items,
                  quickPlayId: resume?.id,
                  onOpen: widget.onOpen,
                  onPlay: widget.onPlay,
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
                style: const TextStyle(color: CinemaPalette.muted),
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
          _block(_Empty(wide ? '剧集库暂无内容' : '没有符合条件的电影'))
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

  Widget _recentShelf(
    String title,
    Future<List<JellyfinItem>>? future, {
    required VoidCallback onAll,
    bool wide = false,
    bool newEpisodes = false,
  }) =>
      SliverToBoxAdapter(
        child: FutureBuilder<List<JellyfinItem>>(
          future: future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.done &&
                !snapshot.hasError) {
              final items = snapshot.data ?? const [];
              if (items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(_left, 0, _left, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ShelfTitle(title, onAll: onAll),
                      const SizedBox(height: 8),
                      const _Empty('暂无最近入库内容'),
                    ],
                  ),
                );
              }
              return _shelf(
                title,
                items,
                onAll: onAll,
                wide: wide,
                newEpisodes: newEpisodes,
              );
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(_left, 0, _left, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ShelfTitle(title, onAll: onAll),
                  if (snapshot.hasError)
                    TextButton.icon(
                      onPressed: () => setState(() {
                        if (newEpisodes) {
                          recentEpisodes = _recent(VideoLibraryKind.episode);
                        } else {
                          recentMovies = _recent(VideoLibraryKind.movie);
                        }
                      }),
                      icon: const Icon(Icons.refresh),
                      label: const Text('加载失败，重试'),
                    )
                  else
                    const LinearProgressIndicator(minHeight: 2),
                ],
              ),
            );
          },
        ),
      );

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
    List<JellyfinItem> items, {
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
            _ShelfTitle(title, onAll: onAll),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, size) {
                final width = wide
                    ? (size.maxWidth * .45)
                        .clamp(148.0, widget.tab == 0 ? 218.0 : 288.0)
                        .toDouble()
                    : 122.0;
                return SizedBox(
                  height: width / (wide ? 16 / 9 : 2 / 3) + 50,
                  child: ListView.separated(
                    key: PageStorageKey('shelf-${widget.tab}-$title'),
                    scrollDirection: Axis.horizontal,
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 14),
                    itemBuilder: (_, index) => SizedBox(
                      width: width,
                      child: _tile(
                        items[index],
                        wide: wide,
                        canPlay: canPlay,
                        newEpisode: newEpisodes,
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
    bool canPlay = false,
    bool newEpisode = false,
  }) =>
      _ShelfTile(
        key: ValueKey(item.id),
        item: item,
        api: widget.api,
        wide: wide,
        newEpisode: newEpisode,
        onOpen: () => widget.onOpen(item),
        onPlay: canPlay ? () => widget.onPlay(item) : null,
      );
}

class _ShelfTitle extends StatelessWidget {
  const _ShelfTitle(this.title, {this.onAll, this.detail});
  final String title;
  final VoidCallback? onAll;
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
            Text(detail!, style: const TextStyle(color: CinemaPalette.muted)),
          if (onAll != null)
            TextButton(onPressed: onAll, child: const Text('查看全部')),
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
          color: CinemaPalette.panel,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(label, style: const TextStyle(color: CinemaPalette.muted)),
      );
}

class _ShelfTile extends StatelessWidget {
  const _ShelfTile({
    super.key,
    required this.item,
    required this.api,
    required this.wide,
    required this.onOpen,
    this.newEpisode = false,
    this.onPlay,
  });
  final JellyfinItem item;
  final JellyfinApi api;
  final bool wide;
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
        hoverColor: CinemaPalette.libraryAccent.withValues(alpha: .10),
        focusColor: CinemaPalette.libraryAccent.withValues(alpha: .18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (wide)
                      _image(
                        api.backdropUrl(item.seriesId ?? item.id, width: 640),
                        fallback: () =>
                            _image(api.imageUrl(item.id), fallback: _missing),
                      )
                    else
                      _image(api.imageUrl(item.id), fallback: _missing),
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
                style: const TextStyle(
                  color: CinemaPalette.muted,
                  fontSize: 12,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _image(Uri url, {required Widget Function() fallback}) =>
      Image.network(
        url.toString(),
        headers: api.mediaHeaders,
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

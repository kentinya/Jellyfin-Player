// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cinema_palette.dart';
import 'jellyfin_api.dart';

enum MovieShelfFilter {
  all('全部'),
  unwatched('未看'),
  watched('已看');

  const MovieShelfFilter(this.label);
  final String label;
}

enum MovieShelfOrder {
  library('媒体库顺序'),
  year('发行年份');

  const MovieShelfOrder(this.label);
  final String label;
}

/// No changes to fetching, navigation, or player ownership. The same items
/// are presented as a watch hub, movie shelf, or series shelf.
class ScreenLibraryView extends StatefulWidget {
  const ScreenLibraryView({
    super.key,
    required this.tab,
    required this.api,
    required this.items,
    required this.resume,
    required this.upNext,
    required this.onOpen,
    required this.onPlay,
    required this.onNavigate,
    this.warning,
  });

  final int tab;
  final JellyfinApi api;
  final List<JellyfinItem> items, resume, upNext;
  final ValueChanged<JellyfinItem> onOpen, onPlay;
  final ValueChanged<int> onNavigate;
  final String? warning;

  @override
  State<ScreenLibraryView> createState() => _ScreenLibraryViewState();
}

class _ScreenLibraryViewState extends State<ScreenLibraryView> {
  MovieShelfFilter filter = MovieShelfFilter.all;
  MovieShelfOrder order = MovieShelfOrder.library;
  static const _left = 28.0;

  Widget _block(Widget child) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(_left, 0, _left, 18),
        sliver: SliverToBoxAdapter(child: child),
      );

  @override
  Widget build(BuildContext context) {
    final movies = widget.items.where((item) => item.type == 'Movie').toList();
    final series = widget.items.where((item) => item.type == 'Series').toList();
    final resume = widget.resume
        .where((i) => i.type == 'Movie' || i.type == 'Episode')
        .toList();
    final next = widget.upNext
        .where((i) =>
            i.type == 'Episode' &&
            !resume.any((r) =>
                r.id == i.id ||
                (r.seriesId != null && r.seriesId == i.seriesId)))
        .toList();
    final seriesWatch = [...resume.where((i) => i.type == 'Episode'), ...next];
    final filtered = movies
        .where((item) => switch (filter) {
              MovieShelfFilter.all => true,
              MovieShelfFilter.unwatched => !item.played,
              MovieShelfFilter.watched => item.played,
            })
        .toList();
    if (order == MovieShelfOrder.year) {
      filtered.sort((a, b) {
        final year = (b.year ?? -1).compareTo(a.year ?? -1);
        if (year != 0) return year;
        final name = a.name.compareTo(b.name);
        return name != 0 ? name : a.id.compareTo(b.id);
      });
    }

    return CustomScrollView(
      key: PageStorageKey('screen-library-${widget.tab}'),
      slivers: [
        if (widget.tab == 0) ...[
          if (widget.warning != null)
            _block(Text(widget.warning!,
                style: const TextStyle(color: Colors.amber))),
          if (resume.isNotEmpty)
            _row('继续观看', resume.take(12).toList(), wide: true, canPlay: true),
          if (next.isNotEmpty)
            _row('接下来追', next.take(12).toList(), wide: true, canPlay: true),
          if (movies.isNotEmpty)
            _row('逛电影库', movies.take(12).toList(),
                onAll: () => widget.onNavigate(1)),
          if (series.isNotEmpty)
            _row('逛剧集库', series.take(12).toList(),
                wide: true, onAll: () => widget.onNavigate(2)),
          if (movies.isEmpty &&
              series.isEmpty &&
              resume.isEmpty &&
              next.isEmpty)
            _block(const _Empty('还没有可浏览的影视内容')),
        ] else if (widget.tab == 1) ...[
          _block(Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final option in MovieShelfFilter.values)
                ChoiceChip(
                    label: Text(option.label),
                    selected: filter == option,
                    onSelected: (_) => setState(() => filter = option)),
              const SizedBox(width: 4),
              PopupMenuButton<MovieShelfOrder>(
                tooltip: '电影排序',
                initialValue: order,
                onSelected: (value) => setState(() => order = value),
                itemBuilder: (_) => [
                  for (final value in MovieShelfOrder.values)
                    PopupMenuItem(value: value, child: Text(value.label)),
                ],
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.sort_rounded, size: 16),
                    const SizedBox(width: 6),
                    Text(order.label),
                  ]),
                ),
              ),
            ],
          )),
          _block(_ShelfTitle('电影海报墙', detail: '${filtered.length} 部')),
          if (filtered.isNotEmpty)
            _grid(filtered, wide: false)
          else
            _block(_Empty(movies.isEmpty ? '电影库暂无内容' : '没有符合筛选条件的电影')),
        ] else ...[
          if (seriesWatch.isNotEmpty)
            _row('接下来追', seriesWatch.take(12).toList(),
                wide: true, canPlay: true),
          _block(_ShelfTitle('剧集目录', detail: '${series.length} 部')),
          if (series.isNotEmpty)
            _grid(series, wide: true)
          else
            _block(const _Empty('剧集库暂无内容')),
        ],
      ],
    );
  }

  Widget _row(
    String title,
    List<JellyfinItem> items, {
    bool wide = false,
    bool canPlay = false,
    VoidCallback? onAll,
  }) =>
      _block(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _ShelfTitle(title, onAll: onAll),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, size) {
          final width = wide
              ? (size.maxWidth * .45).clamp(148.0, 288.0).toDouble()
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
                child: _tile(items[index], wide: wide, canPlay: canPlay),
              ),
            ),
          );
        }),
      ]));

  Widget _grid(List<JellyfinItem> items, {required bool wide}) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(_left, 0, _left, 28),
        sliver: SliverLayoutBuilder(builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns =
              (width / (wide ? 245 : 141)).floor().clamp(1, wide ? 5 : 9);
          final tileWidth = (width - 14 * (columns - 1)) / columns;
          return SliverGrid.builder(
            itemCount: items.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 14,
              mainAxisSpacing: 17,
              mainAxisExtent: tileWidth / (wide ? 16 / 9 : 2 / 3) + 50,
            ),
            itemBuilder: (_, index) => _tile(items[index], wide: wide),
          );
        }),
      );

  Widget _tile(JellyfinItem item, {required bool wide, bool canPlay = false}) =>
      _ShelfTile(
          key: ValueKey(item.id),
          item: item,
          api: widget.api,
          wide: wide,
          onOpen: () => widget.onOpen(item),
          onPlay: canPlay ? () => widget.onPlay(item) : null);
}

class _ShelfTitle extends StatelessWidget {
  const _ShelfTitle(this.title, {this.onAll, this.detail});
  final String title;
  final VoidCallback? onAll;
  final String? detail;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w700))),
        if (detail != null)
          Text(detail!, style: const TextStyle(color: CinemaPalette.muted)),
        if (onAll != null)
          TextButton(onPressed: onAll, child: const Text('查看全部')),
      ]);
}

class _Empty extends StatelessWidget {
  const _Empty(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(26),
        decoration: BoxDecoration(
            color: CinemaPalette.panel,
            borderRadius: BorderRadius.circular(12)),
        child: Text(label, style: const TextStyle(color: CinemaPalette.muted)),
      );
}

class _ShelfTile extends StatelessWidget {
  const _ShelfTile(
      {super.key,
      required this.item,
      required this.api,
      required this.wide,
      required this.onOpen,
      this.onPlay});
  final JellyfinItem item;
  final JellyfinApi api;
  final bool wide;
  final VoidCallback onOpen;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final showEpisode =
        item.type == 'Episode' && item.seriesName?.isNotEmpty == true;
    final title = showEpisode ? item.seriesName! : item.name;
    final details = <String>[
      if (item.type == 'Episode') item.subtitle,
      if (item.year != null && item.type != 'Episode') '${item.year}',
      if (!wide && item.communityRating != null)
        '★ ${item.communityRating!.toStringAsFixed(1)}',
      if (item.played && item.type == 'Movie') '已看',
      if (!wide && item.runTimeTicks != null && item.runTimeTicks! > 0)
        '${(item.runTimeTicks! / 600000000).round()} 分钟',
    ];
    final progress = item.hasResume && (item.runTimeTicks ?? 0) > 0
        ? (item.playbackPositionTicks / item.runTimeTicks!).clamp(0.0, 1.0)
        : null;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onOpen,
        hoverColor: CinemaPalette.accent.withValues(alpha: .12),
        focusColor: CinemaPalette.accent.withValues(alpha: .20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(fit: StackFit.expand, children: [
              if (wide)
                _image(api.backdropUrl(item.seriesId ?? item.id, width: 640),
                    fallback: () =>
                        _image(api.imageUrl(item.id), fallback: _missing))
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
                          foregroundColor: Colors.white),
                      icon: const Icon(Icons.play_arrow_rounded),
                    )),
              if (progress != null)
                Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      color: CinemaPalette.accent,
                      backgroundColor: Colors.black54,
                    )),
            ]),
          )),
          const SizedBox(height: 7),
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (details.isNotEmpty)
            Text(details.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(color: CinemaPalette.muted, fontSize: 12)),
        ]),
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
        child: Icon(wide ? Icons.tv_rounded : Icons.movie_outlined,
            color: Colors.white30),
      ));
}

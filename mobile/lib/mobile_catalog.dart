import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_home.dart';

IconData mobileLibraryIcon(JellyfinLibrary library) {
  if (library.isMusic) return Icons.library_music_outlined;
  if (library.isSeries) return Icons.live_tv_rounded;
  if (library.isMovies) return Icons.movie_outlined;
  return Icons.video_library_outlined;
}

/// A page of media scoped to the real Jellyfin library ID, not the media type.
class MobileCatalog extends StatefulWidget {
  const MobileCatalog({
    super.key,
    required this.api,
    required this.library,
    required this.onOpen,
  });

  final JellyfinApi api;
  final JellyfinLibrary library;
  final ValueChanged<JellyfinItem> onOpen;

  @override
  State<MobileCatalog> createState() => _MobileCatalogState();
}

class _MobileCatalogState extends State<MobileCatalog> {
  static const _pageSize = 48;
  final _items = <JellyfinItem>[];
  final _ids = <String>{};
  var _offset = 0;
  var _more = true;
  var _loading = false;
  var _failed = false;
  int _generation = 0;
  VideoLibraryOrder _order = VideoLibraryOrder.added;
  _MovieWatchFilter _watch = _MovieWatchFilter.all;
  String? _genreId;
  List<JellyfinItem> _genres = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (widget.library.isMovies) unawaited(_loadGenres());
  }

  Future<void> _loadGenres() async {
    try {
      final result =
          await widget.api.fetchMovieGenres(parentId: widget.library.id);
      if (mounted) setState(() => _genres = result);
    } catch (_) {
      // Genre is optional; a server without it can still browse and filter.
    }
  }

  void _reset(VoidCallback change) {
    setState(() {
      change();
      _generation++;
      _items.clear();
      _ids.clear();
      _offset = 0;
      _more = true;
      _loading = false;
      _failed = false;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!_more || _loading) return;
    final generation = _generation;
    final movieLibrary = widget.library.isMovies;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await widget.api.fetchVideoLibraryPage(
        kind: movieLibrary
            ? VideoLibraryKind.movieAndVideo
            : widget.library.isSeries
                ? VideoLibraryKind.series
                : VideoLibraryKind.mixedVideos,
        parentId: widget.library.id,
        startIndex: _offset,
        limit: _pageSize,
        order: movieLibrary ? _order : VideoLibraryOrder.title,
        played: movieLibrary ? _watch.played : null,
        genreId: movieLibrary ? _genreId : null,
      );
      if (!mounted || generation != _generation) return;
      final received = result.receivedCount ?? result.items.length;
      final unique = result.items.where((item) => _ids.add(item.id)).toList();
      final visible = unique.where((item) =>
          item.type == 'Movie' ||
          item.type == 'Episode' ||
          item.type == 'Series' ||
          item.type == 'Video');
      setState(() {
        _offset += received;
        _items.addAll(visible);
        final total = result.total;
        _more = received > 0 &&
            unique.isNotEmpty &&
            (total == null ? received >= _pageSize : _offset < total);
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Widget _movieControls() {
    final genreName =
        _genres.where((item) => item.id == _genreId).firstOrNull?.name;
    return SliverToBoxAdapter(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
        child: Row(children: [
          PopupMenuButton<VideoLibraryOrder>(
            key: const ValueKey('mobile-catalog-sort'),
            tooltip: '排序',
            initialValue: _order,
            onSelected: (value) {
              if (value != _order) _reset(() => _order = value);
            },
            itemBuilder: (_) => [
              for (final value in VideoLibraryOrder.values)
                PopupMenuItem(value: value, child: Text(_orderLabels[value]!)),
            ],
            child: _filterLabel(Icons.sort_rounded, _orderLabels[_order]!),
          ),
          const SizedBox(width: 6),
          PopupMenuButton<_MovieWatchFilter>(
            key: const ValueKey('mobile-catalog-watched'),
            tooltip: '观看状态',
            initialValue: _watch,
            onSelected: (value) {
              if (value != _watch) _reset(() => _watch = value);
            },
            itemBuilder: (_) => [
              for (final value in _MovieWatchFilter.values)
                PopupMenuItem(value: value, child: Text(value.label)),
            ],
            child: _filterLabel(Icons.visibility_outlined, _watch.label),
          ),
          if (_genres.isNotEmpty) ...[
            const SizedBox(width: 6),
            PopupMenuButton<String>(
              key: const ValueKey('mobile-catalog-genre'),
              tooltip: '类型',
              initialValue: _genreId ?? '',
              onSelected: (value) {
                final next = value.isEmpty ? null : value;
                if (next != _genreId) _reset(() => _genreId = next);
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: '', child: Text('全部类型')),
                for (final item in _genres)
                  PopupMenuItem(value: item.id, child: Text(item.name)),
              ],
              child: _filterLabel(Icons.category_outlined, genreName ?? '全部类型'),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _filterLabel(IconData icon, String label) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 11),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 17),
          const SizedBox(width: 6),
          Text(label),
          const Icon(Icons.arrow_drop_down, size: 16),
        ]),
      );

  @override
  Widget build(BuildContext context) => CustomScrollView(slivers: [
        if (widget.library.isMovies) _movieControls(),
        SliverPadding(
          padding: const EdgeInsets.all(14),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 185,
              childAspectRatio: .63,
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
            ),
            itemCount: _items.length,
            itemBuilder: (context, index) {
              final item = _items[index];
              return InkWell(
                key: ValueKey('mobile-item-${item.id}'),
                onTap: () => widget.onOpen(item),
                borderRadius: BorderRadius.circular(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CinemaArtwork(
                            api: widget.api, item: item, wide: false),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(item.seriesName ?? item.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(item.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _loading
                  ? const CircularProgressIndicator()
                  : _failed
                      ? TextButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('片库暂时无法加载，点击重试'),
                        )
                      : _more
                          ? TextButton(
                              onPressed: _load, child: const Text('加载更多'))
                          : _items.isEmpty
                              ? const Text('这个媒体库暂时没有可浏览的影视。')
                              : const SizedBox.shrink(),
            ),
          ),
        ),
      ]);
}

const _orderLabels = {
  VideoLibraryOrder.added: '最近入库',
  VideoLibraryOrder.year: '年份',
  VideoLibraryOrder.title: '片名',
};

enum _MovieWatchFilter {
  all('全部', null),
  unwatched('未看', false),
  watched('已看', true);

  const _MovieWatchFilter(this.label, this.played);
  final String label;
  final bool? played;
}

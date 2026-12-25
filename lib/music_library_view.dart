// Keep the existing Flutter Material import for SDK compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'jellyfin_api.dart';

typedef PlayMusic = void Function(JellyfinItem track, List<JellyfinItem> queue);

class MusicLibraryView extends StatefulWidget {
  const MusicLibraryView({
    super.key,
    required this.api,
    required this.onOpen,
    this.onPlay,
    this.library,
    this.showLibraryTitle = true,
  });

  final JellyfinApi api;
  final JellyfinLibrary? library;
  final bool showLibraryTitle;
  final ValueChanged<JellyfinItem> onOpen;
  final PlayMusic? onPlay;

  @override
  State<MusicLibraryView> createState() => _MusicLibraryViewState();
}

class _MusicLibraryViewState extends State<MusicLibraryView> {
  static const _pageSize = 60;
  final _items = <JellyfinItem>[];
  final _ids = <String>{};
  String _type = 'MusicAlbum';
  String? _error;
  var _offset = 0;
  var _generation = 0;
  var _loading = false;
  var _hasMore = true;
  var _autoSwitch = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _select(String type) {
    if (type == _type) return;
    _generation++;
    _type = type;
    _offset = 0;
    _items.clear();
    _ids.clear();
    _loading = false;
    _hasMore = true;
    _load();
  }

  Future<void> _load() async {
    if (_loading || !_hasMore) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.api.fetchMusicPage(
        type: _type,
        parentId: widget.library?.id,
        startIndex: _offset,
        limit: _pageSize,
      );
      if (!mounted || generation != _generation) return;
      final count = page.receivedCount ?? page.items.length;
      if (_autoSwitch && _type == 'MusicAlbum' && _offset == 0 && count == 0) {
        _autoSwitch = false;
        _select('Audio');
        return;
      }
      setState(() {
        _offset += count;
        _items.addAll(page.items.where((item) => _ids.add(item.id)));
        _hasMore = count > 0 &&
            (page.total == null ? count >= _pageSize : _offset < page.total!);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '音乐加载失败：$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.library case final library? when widget.showLibraryTitle)
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 10, 28, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  library.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'MusicAlbum', label: Text('专辑')),
                  ButtonSegment(value: 'Audio', label: Text('歌曲')),
                ],
                selected: {_type},
                onSelectionChanged: (selection) {
                  _autoSwitch = false;
                  _select(selection.single);
                },
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: CustomScrollView(
              key: ValueKey(_type),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(28, 12, 28, 16),
                  sliver: _type == 'Audio'
                      ? SliverList.builder(
                          itemCount: _items.length,
                          itemBuilder: (context, index) {
                            final track = _items[index];
                            return MusicTrackRow(
                              api: widget.api,
                              item: track,
                              number: index + 1,
                              onTap: () {
                                final play = widget.onPlay;
                                if (play == null) {
                                  widget.onOpen(track);
                                } else {
                                  play(track, List.unmodifiable(_items));
                                }
                              },
                            );
                          },
                        )
                      : SliverGrid.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 220,
                            mainAxisExtent: 210,
                            mainAxisSpacing: 14,
                            crossAxisSpacing: 14,
                          ),
                          itemCount: _items.length,
                          itemBuilder: (context, index) => MusicAlbumTile(
                            api: widget.api,
                            item: _items[index],
                            onTap: () => widget.onOpen(_items[index]),
                          ),
                        ),
                ),
                SliverToBoxAdapter(child: _footer()),
              ],
            ),
          ),
        ],
      );

  Widget _footer() {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: ListTile(
          title: Text(_error!),
          trailing: TextButton(onPressed: _load, child: const Text('重试')),
        ),
      );
    }
    if (!_loading && _hasMore) {
      return Center(
        child: TextButton(onPressed: _load, child: const Text('加载更多')),
      );
    }
    if (!_loading && _items.isEmpty) {
      return Center(child: Text(_type == 'Audio' ? '没有可见的歌曲' : '没有可见的专辑'));
    }
    return const SizedBox.shrink();
  }
}

class MusicArtwork extends StatelessWidget {
  const MusicArtwork({
    super.key,
    required this.api,
    required this.item,
    this.width = 360,
    this.radius = 12,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final int width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [colors.primaryContainer, colors.surfaceContainerHigh],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          item.isAudio ? Icons.music_note_rounded : Icons.album_rounded,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(
        aspectRatio: 1,
        child: Image.network(
          api.imageUrl(item.id, width: width).toString(),
          headers: api.mediaHeaders,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stack) => fallback,
          frameBuilder: (_, image, frame, synchronous) =>
              frame != null || synchronous ? image : fallback,
        ),
      ),
    );
  }
}

class MusicAlbumTile extends StatelessWidget {
  const MusicAlbumTile({
    super.key,
    required this.api,
    required this.item,
    required this.onTap,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Center(
                  child: MusicArtwork(api: api, item: item),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              Text(
                item.artist ?? item.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MusicTrackRow extends StatelessWidget {
  const MusicTrackRow({
    super.key,
    required this.api,
    required this.item,
    required this.onTap,
    this.number,
    this.showFileName = false,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final VoidCallback onTap;
  final int? number;
  final bool showFileName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seconds = (item.runTimeTicks ?? 0) ~/ 10000000;
    final credits = [
      if (item.artist?.isNotEmpty == true) item.artist!,
      if (item.album?.isNotEmpty == true) item.album!,
    ].join(' · ');
    final fileName = showFileName && item.isAudio ? item.fileName : null;
    return ListTile(
      isThreeLine: fileName != null && credits.isNotEmpty,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: SizedBox(
        width: number == null ? 46 : 75,
        child: Row(
          children: [
            if (number != null)
              SizedBox(
                width: 29,
                child: Text('$number', style: theme.textTheme.bodySmall),
              ),
            Expanded(
              child: MusicArtwork(api: api, item: item, width: 96, radius: 7),
            ),
          ],
        ),
      ),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: fileName == null
          ? Text(credits, maxLines: 1, overflow: TextOverflow.ellipsis)
          : Tooltip(
              message: fileName,
              child: Text(
                [if (credits.isNotEmpty) credits, fileName].join('\n'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (seconds > 0)
            Text(
              "${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}",
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(width: 12),
          Icon(Icons.play_arrow_rounded, color: theme.colorScheme.primary),
        ],
      ),
      onTap: onTap,
    );
  }
}

class MusicAlbumPage extends StatefulWidget {
  const MusicAlbumPage({
    super.key,
    required this.api,
    required this.album,
    required this.onPlay,
  });
  final JellyfinApi api;
  final JellyfinItem album;
  final PlayMusic onPlay;

  @override
  State<MusicAlbumPage> createState() => _MusicAlbumPageState();
}

class _MusicAlbumPageState extends State<MusicAlbumPage> {
  late var _tracks = _loadTracks();

  Future<List<JellyfinItem>> _loadTracks() async {
    final tracks = (await widget.api.children(widget.album))
        .where((item) => item.isAudio)
        .toList();
    tracks.sort((a, b) {
      // ParentIndexNumber on Jellyfin audio items is the disc number.
      final disc = (a.parentIndexNumber ?? 1).compareTo(b.parentIndexNumber ?? 1);
      if (disc != 0) return disc;
      final track = switch ((a.indexNumber, b.indexNumber)) {
        (final int left, final int right) => left.compareTo(right),
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
      };
      if (track != 0) return track;
      final name = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return name != 0 ? name : a.id.compareTo(b.id);
    });
    return tracks;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final album = widget.album;
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('专辑')),
      body: FutureBuilder<List<JellyfinItem>>(
        future: _tracks,
        builder: (context, snapshot) {
          final tracks = snapshot.data ?? const <JellyfinItem>[];
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [colors.primaryContainer, colors.surface],
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 136,
                        child: MusicArtwork(api: widget.api, item: album),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              album.name,
                              style: theme.textTheme.headlineSmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              [
                                album.artist,
                                album.subtitle,
                                if (tracks.isNotEmpty) '${tracks.length} 首',
                              ]
                                  .whereType<String>()
                                  .where((value) => value.isNotEmpty)
                                  .join(' · '),
                            ),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: tracks.isEmpty
                                  ? null
                                  : () => widget.onPlay(tracks.first, tracks),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text('播放专辑'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (snapshot.connectionState != ConnectionState.done)
                const SliverToBoxAdapter(child: LinearProgressIndicator())
              else if (snapshot.hasError)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text('曲目加载失败：${snapshot.error}'),
                    trailing: TextButton(
                      onPressed: () => setState(() => _tracks = _loadTracks()),
                      child: const Text('重试'),
                    ),
                  ),
                )
              else if (tracks.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('没有可见的曲目'),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                  sliver: SliverList.builder(
                    itemCount: tracks.length,
                    itemBuilder: (context, index) => MusicTrackRow(
                      api: widget.api,
                      item: tracks[index],
                      number: index + 1,
                      onTap: () => widget.onPlay(tracks[index], tracks),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

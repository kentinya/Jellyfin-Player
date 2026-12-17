import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_home.dart';
import 'mobile_music_playback.dart';

class MobileMusicPage extends StatefulWidget {
  const MobileMusicPage({
    super.key,
    required this.api,
    required this.playback,
    this.libraryId,
    this.title,
  });

  final JellyfinApi api;
  final MobileMusicPlayback playback;
  final String? libraryId, title;

  @override
  State<MobileMusicPage> createState() => _MobileMusicPageState();
}

class _MobileMusicPageState extends State<MobileMusicPage> {
  static const _pageSize = 48;
  final _scroll = ScrollController();
  List<JellyfinItem> _items = [];
  Set<String> _ids = {};
  String _type = 'MusicAlbum';
  var _generation = 0;
  var _offset = 0;
  var _busy = false;
  var _more = true;
  var _autoSingles = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || !_more) return;
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = await widget.api.fetchMusicPage(
        type: _type,
        parentId: widget.libraryId,
        startIndex: _offset,
        limit: _pageSize,
      );
      if (!mounted || generation != _generation) return;
      final count = page.receivedCount ?? page.items.length;
      if (_autoSingles && _type == 'MusicAlbum' && _offset == 0 && count == 0) {
        _autoSingles = false;
        _reset('Audio');
        return;
      }
      setState(() {
        final fresh = page.items.where((item) => _ids.add(item.id)).toList();
        _items.addAll(fresh);
        _offset += count;
        final total = page.total;
        _more = count > 0 &&
            fresh.isNotEmpty &&
            (total == null ? count >= _pageSize : _offset < total);
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = '无法读取音乐库，请检查 Jellyfin 连接。');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  void _reset(String type) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _generation++;
      _type = type;
      _offset = 0;
      _busy = false;
      _more = true;
      _items = [];
      _ids = {};
    });
    unawaited(_load());
  }

  void _run(Future<void> Function() change) {
    unawaited(Future<void>.sync(change).catchError((Object _) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('这次音乐操作没有完成，请重试。')),
        );
      }
    }));
  }

  void _start(JellyfinItem item, List<JellyfinItem> queue) =>
      _run(() => widget.playback.start(item, queue));

  Widget _cover(JellyfinItem item, double size) => SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: CinemaArtwork(api: widget.api, item: item, wide: false),
        ),
      );

  Future<void> _album(JellyfinItem album) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .8,
        child: _AlbumTracks(
          api: widget.api,
          album: album,
          play: (track, queue) {
            Navigator.of(sheet).pop();
            _start(track, queue);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title ?? '音乐'),
          actions: [
            IconButton(
              tooltip: '刷新音乐库',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => _reset(_type),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<String>(
                    selected: {_type},
                    segments: const [
                      ButtonSegment(value: 'MusicAlbum', label: Text('专辑')),
                      ButtonSegment(value: 'Audio', label: Text('歌曲')),
                    ],
                    onSelectionChanged: (values) {
                      _autoSingles = false;
                      if (values.single != _type) _reset(values.single);
                    },
                  ),
                ),
              ),
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    if (_type == 'Audio')
                      SliverList.builder(
                        itemCount: _items.length,
                        itemBuilder: (_, i) {
                          final item = _items[i];
                          return _TrackRow(
                            cover: _cover(item, 39),
                            item: item,
                            onTap: () => _start(item, List.of(_items)),
                          );
                        },
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 195,
                            childAspectRatio: .83,
                            mainAxisSpacing: 13,
                            crossAxisSpacing: 12,
                          ),
                          itemCount: _items.length,
                          itemBuilder: (_, i) {
                            final item = _items[i];
                            return InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _album(item),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: CinemaArtwork(
                                          api: widget.api,
                                          item: item,
                                          wide: false),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Center(
                        child: _error != null
                            ? TextButton.icon(
                                onPressed: _load,
                                icon: const Icon(Icons.refresh_rounded),
                                label: Text('$_error 重试'),
                              )
                            : _busy
                                ? const SizedBox.shrink()
                                : _items.isEmpty
                                    ? const Padding(
                                        padding: EdgeInsets.all(18),
                                        child: Text('这个媒体库还没有可显示的音乐。'),
                                      )
                                    : _more
                                        ? TextButton(
                                            onPressed: _load,
                                            child: const Text('加载更多'),
                                          )
                                        : const SizedBox(height: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow(
      {required this.item, required this.cover, required this.onTap});
  final JellyfinItem item;
  final Widget cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: cover,
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: item.artist == null
            ? null
            : Text(item.artist!, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.play_arrow_rounded),
        onTap: onTap,
      );
}

class _AlbumTracks extends StatefulWidget {
  const _AlbumTracks(
      {required this.api, required this.album, required this.play});
  final JellyfinApi api;
  final JellyfinItem album;
  final void Function(JellyfinItem, List<JellyfinItem>) play;

  @override
  State<_AlbumTracks> createState() => _AlbumTracksState();
}

class _AlbumTracksState extends State<_AlbumTracks> {
  late var _future = widget.api.children(widget.album);

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Column(children: [
          ListTile(
            title: Text(widget.album.name,
                style: Theme.of(context).textTheme.titleLarge),
            trailing: IconButton(
              tooltip: '关闭专辑',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<JellyfinItem>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(
                          () => _future = widget.api.children(widget.album)),
                      child: const Text('专辑加载失败，重试'),
                    ),
                  );
                }
                final items = (snapshot.data ?? [])
                    .where((item) => item.isAudio)
                    .toList();
                if (items.isEmpty) {
                  return const Center(child: Text('这个专辑没有可播放的歌曲。'));
                }
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, index) => _TrackRow(
                    item: items[index],
                    cover: SizedBox(
                      width: 32,
                      child: Center(child: Text('${index + 1}')),
                    ),
                    onTap: () => widget.play(items[index], items),
                  ),
                );
              },
            ),
          ),
        ]),
      );
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/music_lyrics_view.dart';
import 'package:jellyfin_universal_player/music_playback_session.dart';
import 'package:jellyfin_universal_player/queue_controller.dart';

import 'mobile_home.dart';
import 'mobile_music_engine.dart';
import 'mobile_lan_http.dart';
import 'mobile_music_system.dart';

class MobileMusicPage extends StatefulWidget {
  const MobileMusicPage({
    super.key,
    required this.api,
    this.libraryId,
    this.title,
    this.engine,
    this.system,
  });

  final JellyfinApi api;
  final String? libraryId, title;
  final MobileMusicEngine? engine;
  final MobileMusicSystem? system;

  @override
  State<MobileMusicPage> createState() => _MobileMusicPageState();
}

class _MobileMusicPageState extends State<MobileMusicPage>
    with WidgetsBindingObserver {
  static const _pageSize = 48;
  final _state = ValueNotifier(0);
  final _showQueue = ValueNotifier(false);
  final _scroll = ScrollController();
  late final _engine = widget.engine ??
      NativeMobileMusicEngine(
          resolve: (uri) => MobileLanMedia.resolve(widget.api, uri, image: false));
  late final _session = MusicPlaybackSession(
    engine: _engine,
    onChange: () {
      if (!_disposed) {
        _state.value++;
        _publishToSystem(force: true);
      }
    },
  );
  late final _engineSubs = <StreamSubscription<dynamic>>[
    _engine.completed.listen((completed) {
      if (completed &&
          mounted &&
          _wantsMusic &&
          (!_background || _backgroundReady)) {
        _run(() => _startPlaying(() => _session.next(completed: true)));
      }
    }),
    _engine.errors.listen((_) => _session.engineError('无法播放这首歌')),
    _engine.changes.listen((_) => _publishToSystem()),
  ];
  List<JellyfinItem> _items = [];
  Set<String> _ids = {};
  String _type = 'MusicAlbum';
  var _generation = 0;
  var _offset = 0;
  var _busy = false;
  var _more = true;
  var _autoSingles = true;
  var _background = false;
  var _disposed = false;
  late final MobileMusicSystem? _system = widget.system ??
      (!kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android &&
              widget.engine == null
          ? AndroidMobileMusicSystem.shared
          : null);
  final _systemOwner = DateTime.now().microsecondsSinceEpoch;
  final _publishClock = Stopwatch()..start();
  StreamSubscription<MobileMusicCommand>? _systemCommands;
  bool _backgroundReady = false, _wantsMusic = false, _systemAcquired = false;
  bool _startingMusic = false;
  int _playIntent = 0, _publishedAt = -1000;
  Object? _publishedKey;

  double? _seekPreview;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final _ = _engineSubs;
    _systemCommands = _system?.commands
        .where((command) => command.owner == _systemOwner)
        .listen((command) => _receiveSystemAction(command.action));
    unawaited(_load());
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

  Future<void> _startPlaying(Future<void> Function() play) async {
    if (_disposed || (_background && !_backgroundReady)) return;
    final generation = ++_playIntent;
    final access =
        await _system?.acquire(_systemOwner) ?? MobileMusicAccess.foreground;
    if (_disposed) {
      await _system?.release(_systemOwner);
      return;
    }
    if (generation != _playIntent) return;
    _systemAcquired = access != MobileMusicAccess.denied && _system != null;
    _backgroundReady = access == MobileMusicAccess.background;
    if (access == MobileMusicAccess.denied) {
      throw StateError('Android audio focus is not available');
    }
    if (_background && !_backgroundReady) return;
    _wantsMusic = true;
    _startingMusic = true;
    _engine.allowForeground();
    try {
      await play();
    } finally {
      if (!_disposed && generation == _playIntent) {
        _startingMusic = false;
        _publishToSystem(force: true);
      }
    }
  }

  Future<void> _pauseMusic() async {
    _playIntent++;
    _wantsMusic = false;
    _startingMusic = false;
    // Blocks a song still loading from automatically playing after Pause.
    await _engine.pauseForBackground();
    _publishToSystem(force: true);
  }

  void _receiveSystemAction(MobileMusicAction action) {
    if (_disposed) return;
    if (action == MobileMusicAction.serviceStopped) {
      _backgroundReady = false;
      _systemAcquired = false;
      if (_background) _run(_pauseMusic);
      return;
    }
    if (action == MobileMusicAction.pause) {
      _run(_pauseMusic);
    } else if (action == MobileMusicAction.stop) {
      _run(() async {
        await _pauseMusic();
        _backgroundReady = false;
        _systemAcquired = false;
        await _system?.release(_systemOwner);
      });
    } else if (_session.current != null && !_session.loading) {
      switch (action) {
        case MobileMusicAction.play:
          if (!_engine.playing) _run(() => _startPlaying(_resumeMusic));
        case MobileMusicAction.next:
          if (_session.controller?.canGoNext == true) {
            _run(() => _startPlaying(() => _session.next()));
          }
        case MobileMusicAction.previous:
          if (_session.controller?.canGoPrevious == true) {
            _run(() => _startPlaying(_session.previous));
          }
        case MobileMusicAction.pause ||
              MobileMusicAction.stop ||
              MobileMusicAction.serviceStopped:
          break;
      }
    }
  }

  Future<void> _resumeMusic() async {
    final currentIndex = _session.controller?.index;
    if (_session.error != null && currentIndex != null) {
      await _session.select(currentIndex);
    } else {
      await _engine.setPlaying(true);
    }
  }

  void _publishToSystem({bool force = false}) {
    final system = _system;
    if (_disposed || !_systemAcquired || system == null) return;
    final item = _session.current;
    final controller = _session.controller;
    final playing = _engine.playing && _wantsMusic;
    final loading =
        !playing && (_session.loading || _startingMusic) && _wantsMusic;
    final previous = !loading && controller?.canGoPrevious == true;
    final next = !loading && controller?.canGoNext == true;
    final duration = _engine.duration + _session.streamOffset;
    final key = (item?.id, playing, loading, previous, next, duration);
    final now = _publishClock.elapsedMilliseconds;
    if (!force && key == _publishedKey && now - _publishedAt < 900) return;
    _publishedKey = key;
    _publishedAt = now;
    unawaited(system.publish(
      _systemOwner,
      MobileMusicSnapshot(
        title: item?.name,
        artist: item?.artist ?? item?.album,
        duration: duration,
        position: _session.position,
        playing: playing,
        loading: loading,
        hasTrack: item != null,
        previous: previous,
        next: next,
      ),
    ));
  }

  void _start(JellyfinItem item, List<JellyfinItem> queue) {
    _run(() => _startPlaying(() => _session.start(widget.api, item, queue)));
  }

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

  void _nowPlaying() {
    _showQueue.value = false;
    unawaited(Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          body: _live((context) {
            final item = _session.current;
            return item == null
                ? const SizedBox.shrink()
                : MusicLyricsView(
                    key: ValueKey(item.id),
                    title: item.name,
                    artist: item.artist,
                    album: item.album,
                    artwork: _cover(item, 310),
                    reload: () => _session.fetchLyrics(item),
                    position: _session.position,
                    seek: (position) => _run(() => _seek(position)),
                    showingQueue: _showQueue,
                    queue: _queue(),
                    queueCount: _session.queue.length,
                  );
          }),
          bottomNavigationBar: _live(
            (context) =>
                SafeArea(top: false, child: _transport(detailed: true)),
          ),
        ),
      ),
    ));
  }

  Future<void> _seek(Duration position) {
    final local = position - _session.streamOffset;
    final duration = _engine.duration;
    if (duration <= Duration.zero) return Future.value();
    return _engine.seek(local < Duration.zero
        ? Duration.zero
        : local > duration
            ? duration
            : local);
  }

  Widget _live(WidgetBuilder builder) => AnimatedBuilder(
        animation: _state,
        builder: (_, __) => StreamBuilder<void>(
          stream: _engine.changes,
          builder: (context, _) => builder(context),
        ),
      );

  Widget _queue() => ListView.builder(
        itemCount: _session.queue.length,
        itemBuilder: (context, index) {
          final item = _session.queue[index];
          return ListTile(
            dense: true,
            leading: Text('${index + 1}'),
            selected: item.id == _session.current?.id,
            title:
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: item.artist == null
                ? null
                : Text(item.artist!,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () =>
                _run(() => _startPlaying(() => _session.select(index))),
          );
        },
      );

  Widget _cover(JellyfinItem item, double size) => SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: CinemaArtwork(api: widget.api, item: item, wide: false),
        ),
      );

  Widget _transport({bool detailed = false}) {
    final item = _session.current;
    if (item == null) return const SizedBox.shrink();
    final controller = _session.controller;
    final waiting = _session.loading;
    final duration = _engine.duration;
    final position = _session.position;
    final offset = _session.streamOffset;
    final length = (duration + offset).inMilliseconds;
    final sliderStart = offset.inMilliseconds;
    final canSeek = !waiting && length > sliderStart;
    final repeat = controller?.repeat ?? RepeatMode.off;
    return Material(
      color: cinemaGlass,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (waiting) const LinearProgressIndicator(minHeight: 2),
          if (_session.error != null)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text('这首歌暂时无法播放，请重试或选择其他歌曲。'),
            ),
          if (detailed && canSeek)
            Slider(
              min: sliderStart.toDouble(),
              max: length.toDouble(),
              value: (_seekPreview ?? position.inMilliseconds)
                  .clamp(sliderStart, length)
                  .toDouble(),
              onChanged: (value) {
                _seekPreview = value;
                _state.value++;
              },
              onChangeEnd: (value) {
                _seekPreview = null;
                _state.value++;
                _run(() => _seek(Duration(milliseconds: value.round())));
              },
              semanticFormatterCallback: (value) => _time(value.round()),
            ),
          if (detailed && length > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 19),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_time(position.inMilliseconds)),
                  Text(_time(length))
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(11, 4, 5, 4),
            child: Row(
              children: [
                if (!detailed)
                  Expanded(
                    child: InkWell(
                      onTap: _nowPlaying,
                      borderRadius: BorderRadius.circular(8),
                      child: Row(children: [
                        _cover(item, 40),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.name,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              const Text('正在播放 · 歌词和队列',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11)),
                            ],
                          ),
                        ),
                      ]),
                    ),
                  )
                else ...[
                  const Spacer(),
                  IconButton(
                    tooltip: '随机播放',
                    color: controller?.shuffle == true
                        ? cinemaAccent
                        : Colors.white54,
                    onPressed: waiting ? null : _session.toggleShuffle,
                    icon: const Icon(Icons.shuffle_rounded),
                  ),
                ],
                if (detailed)
                  IconButton(
                    tooltip: '上一首',
                    onPressed: !waiting && controller?.canGoPrevious == true
                        ? () => _run(() => _startPlaying(_session.previous))
                        : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                IconButton(
                  tooltip: _engine.playing ? '暂停' : '播放',
                  onPressed: waiting
                      ? null
                      : () => _run(_engine.playing
                          ? _pauseMusic
                          : () => _startPlaying(_resumeMusic)),
                  icon: Icon(_engine.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                ),
                IconButton(
                  tooltip: '下一首',
                  onPressed: !waiting && controller?.canGoNext == true
                      ? () => _run(() => _startPlaying(() => _session.next()))
                      : null,
                  icon: const Icon(Icons.skip_next_rounded),
                ),
                if (detailed) ...[
                  IconButton(
                    tooltip: switch (repeat) {
                      RepeatMode.off => '循环关闭',
                      RepeatMode.all => '列表循环',
                      RepeatMode.one => '单曲循环',
                    },
                    color: repeat == RepeatMode.off
                        ? Colors.white54
                        : cinemaAccent,
                    onPressed: waiting ? null : _session.cycleRepeat,
                    icon: Icon(repeat == RepeatMode.one
                        ? Icons.repeat_one_rounded
                        : Icons.repeat_rounded),
                  ),
                  const Spacer(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _time(int ms) {
    final seconds = (ms ~/ 1000).clamp(0, 1 << 24);
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _background = true;
      if (!_backgroundReady) _run(_pauseMusic);
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      if (_wantsMusic) _engine.allowForeground();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _playIntent++;
    unawaited(_systemCommands?.cancel());
    unawaited(_system?.release(_systemOwner));
    WidgetsBinding.instance.removeObserver(this);
    for (final subscription in _engineSubs) {
      unawaited(subscription.cancel());
    }
    _generation++;
    final pausing = _engine.pauseForBackground();
    final stopping = _session.dispose();
    unawaited(() async {
      try {
        await Future.wait([pausing, stopping]);
      } catch (_) {
        // Leaving the route never hangs on a failed network report.
      } finally {
        await _engine.dispose();
      }
    }());
    _scroll.dispose();
    _state.dispose();
    _showQueue.dispose();
    super.dispose();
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
        bottomNavigationBar: _live(
          (context) => SafeArea(top: false, child: _transport()),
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

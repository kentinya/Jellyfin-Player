import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/music_lyrics_view.dart';
import 'package:jellyfin_universal_player/music_playback_session.dart';
import 'package:jellyfin_universal_player/queue_controller.dart';

import 'mobile_home.dart';
import 'mobile_music_playback.dart';

/// Supplies the global transport's tooltips with an overlay above the
/// Navigator. The navigator stays mounted and layout reserves room for the bar.
class MobileMusicShell extends StatefulWidget {
  const MobileMusicShell({
    super.key,
    required this.navigator,
    required this.navigatorKey,
    this.playback,
  });
  final Widget navigator;
  final GlobalKey<NavigatorState> navigatorKey;
  final MobileMusicPlayback? playback;

  @override
  State<MobileMusicShell> createState() => _MobileMusicShellState();
}

class _MobileMusicShellState extends State<MobileMusicShell> {
  late final _entry = OverlayEntry(
      builder: (_) => Column(children: [
            Expanded(child: widget.navigator),
            if (widget.playback case final playback?)
              MobileMusicBar(
                  playback: playback, navigatorKey: widget.navigatorKey),
          ]));

  @override
  void didUpdateWidget(MobileMusicShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigator != widget.navigator ||
        oldWidget.playback != widget.playback) {
      _entry.markNeedsBuild();
    }
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// The one transport outside browsing routes. The lyrics route reuses the same
/// application-owned session, even when opened from a different library.
class MobileMusicBar extends StatefulWidget {
  const MobileMusicBar({
    super.key,
    required this.playback,
    required this.navigatorKey,
  });
  final MobileMusicPlayback playback;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<MobileMusicBar> createState() => _MobileMusicBarState();
}

class _MobileMusicBarState extends State<MobileMusicBar> {
  final _showQueue = ValueNotifier(false);
  bool _detailedRoute = false;
  final _seekPreview = ValueNotifier<double?>(null);

  MobileMusicPlayback get music => widget.playback;
  MusicPlaybackSession get _session => music.session;

  @override
  void dispose() {
    _showQueue.dispose();
    _seekPreview.dispose();
    super.dispose();
  }

  void _run(Future<void> Function() change) {
    unawaited(Future<void>.sync(change).catchError((Object _) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('这次音乐操作没有完成，请重试。')),
        );
      }
    }));
  }

  Future<void> _nowPlaying() async {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null || _detailedRoute) return;
    _showQueue.value = false;
    setState(() => _detailedRoute = true);
    try {
      await navigator.push<void>(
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
                      seek: (position) => _run(() => music.seek(position)),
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
      );
    } finally {
      if (mounted) setState(() => _detailedRoute = false);
    }
  }

  Widget _live(WidgetBuilder builder) => AnimatedBuilder(
      animation: Listenable.merge([music, _seekPreview]),
      builder: (context, _) => builder(context));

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
            onTap: () => _run(() => music.select(index)),
          );
        },
      );

  Widget _cover(JellyfinItem item, double size) => SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: CinemaArtwork(api: music.api, item: item, wide: false),
        ),
      );

  Widget _transport({bool detailed = false}) {
    final item = _session.current;
    if (item == null) return const SizedBox.shrink();
    final controller = _session.controller;
    final waiting = _session.loading;
    final duration = music.duration;
    final position = _session.position;
    final offset = _session.streamOffset;
    final length = (duration + offset).inMilliseconds;
    final sliderStart = offset.inMilliseconds;
    final canSeek = !waiting && length > sliderStart;
    final repeat = controller?.repeat ?? RepeatMode.off;
    final palette = CinemaGlassPalette.of(context);
    return Material(
      color: palette.surface,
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
              value: (_seekPreview.value ?? position.inMilliseconds)
                  .clamp(sliderStart, length)
                  .toDouble(),
              onChanged: (value) {
                _seekPreview.value = value;
              },
              onChangeEnd: (value) {
                _seekPreview.value = null;
                _run(() => music.seek(Duration(milliseconds: value.round())));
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
                              Text(
                                  music.playRequested && !music.playing
                                      ? '播放暂时中断 · 歌词和队列'
                                      : music.playRequested
                                          ? '正在播放 · 歌词和队列'
                                          : '已暂停 · 歌词和队列',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11)),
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
                        ? palette.accent
                        : palette.muted,
                    onPressed: waiting ? null : _session.toggleShuffle,
                    icon: const Icon(Icons.shuffle_rounded),
                  ),
                ],
                if (detailed)
                  IconButton(
                    tooltip: '上一首',
                    onPressed: !waiting && controller?.canGoPrevious == true
                        ? () => _run(music.previous)
                        : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                IconButton(
                  tooltip: music.playRequested ? '暂停' : '播放',
                  onPressed: waiting ? null : () => _run(music.toggle),
                  icon: Icon(music.playRequested
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                ),
                IconButton(
                  tooltip: '下一首',
                  onPressed: !waiting && controller?.canGoNext == true
                      ? () => _run(music.next)
                      : null,
                  icon: const Icon(Icons.skip_next_rounded),
                ),
                if (!detailed)
                  IconButton(
                    tooltip: '关闭音乐条',
                    onPressed: () => _run(music.reset),
                    icon: const Icon(Icons.close_rounded),
                  ),
                if (detailed) ...[
                  IconButton(
                    tooltip: switch (repeat) {
                      RepeatMode.off => '循环关闭',
                      RepeatMode.all => '列表循环',
                      RepeatMode.one => '单曲循环',
                    },
                    color: repeat == RepeatMode.off
                        ? palette.muted
                        : palette.accent,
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
  Widget build(BuildContext context) => _live((context) {
        if (_detailedRoute || music.videoActive || _session.current == null) {
          return const SizedBox.shrink();
        }
        return SafeArea(top: false, child: _transport());
      });
}

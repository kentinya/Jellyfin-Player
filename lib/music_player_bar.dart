// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;

import 'jellyfin_api.dart';
import 'music_library_view.dart';
import 'music_lyrics.dart';
import 'music_lyrics_view.dart';
import 'queue_controller.dart';

abstract class MusicControls implements Listenable {
  JellyfinItem? get current;
  JellyfinApi? get currentApi;
  Future<List<MusicLyricLine>> fetchLyrics(JellyfinItem track);
  List<JellyfinItem> get queue;
  MusicQueueController? get controller;
  Duration get position;
  Duration get duration;
  bool get playing;
  double get volume;
  Future<void> setVolume(double value);
  bool get loading;
  String? get error;
  Future<void> playPause();
  Future<void> seek(Duration target);
  Future<void> previous();
  Future<void> next();
  Future<void> select(int index);
  Future<void> stop();
  void toggleShuffle();
  void cycleRepeat();
}

/// The global player bar sits beside the route Navigator, not inside it.
/// This overlay lets its tooltips work without putting the bar in every route.
class DesktopOverlay extends StatefulWidget {
  const DesktopOverlay({super.key, required this.child});
  final Widget child;

  @override
  State<DesktopOverlay> createState() => _DesktopOverlayState();
}

class _DesktopOverlayState extends State<DesktopOverlay> {
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(DesktopOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child) _entry.markNeedsBuild();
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

class MusicPlayerBar extends StatefulWidget {
  const MusicPlayerBar({
    super.key,
    required this.audio,
    required this.navigatorKey,
  });

  final MusicControls audio;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<MusicPlayerBar> createState() => _MusicPlayerBarState();
}

class _MusicPlayerBarState extends State<MusicPlayerBar> {
  final _showingQueue = ValueNotifier<bool>(false);
  PageRoute<void>? _nowPlaying;
  MusicControls get audio => widget.audio;
  GlobalKey<NavigatorState> get navigatorKey => widget.navigatorKey;

  @override
  void dispose() {
    _showingQueue.dispose();
    super.dispose();
  }

  Widget _queueList(BuildContext context, {required bool dismissOnSelect}) =>
      ListView.builder(
        itemCount: audio.queue.length,
        padding: const EdgeInsets.only(bottom: 8),
        itemBuilder: (context, index) {
          final item = audio.queue[index];
          final active = index == audio.controller?.index ||
              (audio.controller == null && item.id == audio.current?.id);
          final colors = Theme.of(context).colorScheme;
          return ListTile(
            selected: active,
            selectedTileColor: colors.primary.withValues(alpha: .12),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            leading: SizedBox(
              width: 30,
              child: active
                  ? Icon(Icons.equalizer_rounded,
                      color: colors.primary, size: 19)
                  : Text('${index + 1}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.onSurfaceVariant)),
            ),
            title:
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: item.subtitle.isEmpty
                ? null
                : Text(item.subtitle,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () {
              if (dismissOnSelect) Navigator.of(context).pop();
              audio.select(index);
            },
          );
        },
      );

  Future<void> _showQueue() async {
    if (_nowPlaying != null) {
      _showingQueue.value = true;
      return;
    }
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    await showModalBottomSheet<void>(
      context: navigator.context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .65,
          child: ListenableBuilder(
            listenable: audio,
            builder: (context, _) => Column(children: [
              const ListTile(title: Text('播放队列')),
              Expanded(child: _queueList(context, dismissOnSelect: true)),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _showNowPlaying({bool toggle = false}) async {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    if (_nowPlaying case final route?) {
      if (toggle && route.isCurrent) {
        navigator.pop();
      } else {
        _showingQueue.value = false;
      }
      return;
    }
    _showingQueue.value = false;
    final route = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/music/now-playing'),
      transitionDuration: const Duration(milliseconds: 180),
      reverseTransitionDuration: const Duration(milliseconds: 150),
      transitionsBuilder: (context, animation, secondary, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (context, animation, secondary) => ListenableBuilder(
        listenable: audio,
        builder: (context, _) {
          final track = audio.current;
          if (track == null) {
            return Material(
              color: const Color(0xFF121419),
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('没有正在播放的歌曲',
                      style: TextStyle(color: Colors.white70)),
                  TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('返回音乐库')),
                ]),
              ),
            );
          }
          final api = audio.currentApi;
          return MusicLyricsView(
            key: ValueKey((api, track.id)),
            title: track.name,
            artist: track.artist,
            album: track.album,
            artwork: api == null
                ? null
                : MusicArtwork(api: api, item: track, width: 640, radius: 12),
            reload: () => audio.fetchLyrics(track),
            position: audio.position,
            seek: audio.loading ? null : audio.seek,
            showingQueue: _showingQueue,
            queue: _queueList(context, dismissOnSelect: false),
            queueCount: audio.queue.length,
          );
        },
      ),
    );
    setState(() => _nowPlaying = route);
    try {
      await navigator.push(route);
    } finally {
      if (mounted && identical(_nowPlaying, route)) {
        setState(() => _nowPlaying = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: audio,
        builder: (context, _) {
          final item = audio.current;
          if (item == null) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final length = audio.duration.inMilliseconds;
          final position = audio.position.inMilliseconds.clamp(0, length);
          final multi = audio.queue.length > 1;
          final api = audio.currentApi;
          final themeButton = IconButton.styleFrom(
            visualDensity: VisualDensity.compact,
            foregroundColor: colors.onSurfaceVariant,
          );

          Widget action(String label, IconData icon, VoidCallback? press,
                  {bool active = false}) =>
              IconButton(
                  tooltip: label,
                  icon: Icon(icon, size: 19),
                  color: active ? colors.primary : null,
                  style: active
                      ? themeButton.copyWith(
                          foregroundColor:
                              WidgetStatePropertyAll(colors.primary))
                      : themeButton,
                  onPressed: press);

          return Material(
            color: colors.surface,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.outlineVariant)),
                gradient: LinearGradient(
                    colors: [colors.surfaceContainer, colors.surface],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 9, 14, 7),
                  child: Row(
                    children: [
                      Expanded(
                          flex: 3,
                          child: Row(children: [
                            Tooltip(
                              message:
                                  _nowPlaying == null ? '打开正在播放' : '收起正在播放',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _showNowPlaying(toggle: true),
                                child: SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: api == null
                                        ? DecoratedBox(
                                            decoration: BoxDecoration(
                                                color: colors.primaryContainer,
                                                borderRadius:
                                                    BorderRadius.circular(10)),
                                            child: Icon(
                                                Icons.graphic_eq_rounded,
                                                color:
                                                    colors.onPrimaryContainer))
                                        : MusicArtwork(
                                            api: api,
                                            item: item,
                                            width: 112,
                                            radius: 10)),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text(item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall),
                                  const SizedBox(height: 3),
                                  Text(
                                      audio.error ??
                                          (audio.loading
                                              ? '正在打开音频…'
                                              : item.subtitle),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                              color: audio.error == null
                                                  ? colors.onSurfaceVariant
                                                  : colors.error)),
                                ])),
                          ])),
                      Expanded(
                          flex: 5,
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  action('随机播放', Icons.shuffle_rounded,
                                      multi ? audio.toggleShuffle : null,
                                      active:
                                          audio.controller?.shuffle == true),
                                  action('上一首', Icons.skip_previous_rounded,
                                      audio.controller?.canGoPrevious == true
                                          ? () => audio.previous()
                                          : null),
                                  const SizedBox(width: 5),
                                  IconButton.filled(
                                    tooltip: audio.playing ? '暂停' : '播放',
                                    style: IconButton.styleFrom(
                                        minimumSize: const Size.square(42),
                                        padding: const EdgeInsets.all(6)),
                                    icon: Icon(
                                        audio.playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        size: 24),
                                    onPressed: audio.loading
                                        ? null
                                        : () => audio.playPause(),
                                  ),
                                  const SizedBox(width: 5),
                                  action('下一首', Icons.skip_next_rounded,
                                      audio.controller?.canGoNext == true
                                          ? () => audio.next()
                                          : null),
                                  action(
                                      '循环播放',
                                      audio.controller?.repeat == RepeatMode.one
                                          ? Icons.repeat_one_rounded
                                          : Icons.repeat_rounded,
                                      audio.cycleRepeat,
                                      active: audio.controller?.repeat !=
                                          RepeatMode.off),
                                ]),
                            if (length > 0)
                              Row(children: [
                                SizedBox(
                                    width: 40,
                                    child: Text(
                                        _time(Duration(milliseconds: position)),
                                        textAlign: TextAlign.right,
                                        style: theme.textTheme.labelSmall)),
                                Expanded(
                                    child: SizedBox(
                                        height: 24,
                                        child: _TrackSlider(
                                          key: ValueKey(item.id),
                                          position: position,
                                          length: length,
                                          enabled: !audio.loading,
                                          onSeek: audio.seek,
                                        ))),
                                SizedBox(
                                    width: 40,
                                    child: Text(_time(audio.duration),
                                        style: theme.textTheme.labelSmall)),
                              ])
                            else
                              const SizedBox(height: 24),
                          ])),
                      Expanded(
                          flex: 3,
                          child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                MenuAnchor(
                                  menuChildren: [
                                    ListenableBuilder(
                                      listenable: audio,
                                      builder: (context, _) => SizedBox(
                                        width: 205,
                                        child: Row(children: [
                                          Expanded(
                                            child: Slider(
                                              key: const ValueKey('music-volume'),
                                              value: audio.volume,
                                              max: 100,
                                              semanticFormatterCallback: (value) =>
                                                  '音乐音量 ${value.round()}%',
                                              onChanged: audio.setVolume,
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.only(right: 12),
                                            child: Text('${audio.volume.round()}%'),
                                          ),
                                        ]),
                                      ),
                                    ),
                                  ],
                                  builder: (context, controller, child) => action(
                                    '音乐音量',
                                    audio.volume == 0
                                        ? Icons.volume_off_rounded
                                        : Icons.volume_up_rounded,
                                    () => controller.isOpen
                                        ? controller.close()
                                        : controller.open(),
                                  ),
                                ),
                                action('歌词', Icons.lyrics_outlined,
                                    () => _showNowPlaying()),
                                action('播放队列', Icons.queue_music_rounded,
                                    _showQueue),
                                action('停止音乐', Icons.stop_rounded, () async {
                                  if (_nowPlaying?.isCurrent == true) {
                                    navigatorKey.currentState?.pop();
                                  }
                                  await audio.stop();
                                }),
                              ])),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}

String _time(Duration time) {
  final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '${time.inMinutes}:$seconds';
}

class _TrackSlider extends StatefulWidget {
  const _TrackSlider(
      {super.key,
      required this.position,
      required this.length,
      required this.enabled,
      required this.onSeek});
  final int position, length;
  final bool enabled;
  final ValueChanged<Duration> onSeek;

  @override
  State<_TrackSlider> createState() => _TrackSliderState();
}

class _TrackSliderState extends State<_TrackSlider> {
  double? _preview;

  @override
  void didUpdateWidget(_TrackSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _preview = null;
  }

  @override
  Widget build(BuildContext context) => SliderTheme(
      data: SliderTheme.of(context).copyWith(
          trackHeight: 3,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5)),
      child: Slider(
        value: (_preview ?? widget.position.toDouble())
            .clamp(0.0, widget.length.toDouble()),
        max: widget.length.toDouble(),
        semanticFormatterCallback: (ms) =>
            _time(Duration(milliseconds: ms.round())),
        onChanged:
            widget.enabled ? (value) => setState(() => _preview = value) : null,
        onChangeEnd: (value) {
          setState(() => _preview = null);
          widget.onSeek(Duration(milliseconds: value.round()));
        },
      ));
}

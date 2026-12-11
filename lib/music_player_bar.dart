// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;

import 'jellyfin_api.dart';
import 'queue_controller.dart';

abstract class MusicControls implements Listenable {
  JellyfinItem? get current;
  List<JellyfinItem> get queue;
  MusicQueueController? get controller;
  Duration get position;
  Duration get duration;
  bool get playing;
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

class MusicPlayerBar extends StatelessWidget {
  const MusicPlayerBar({
    super.key,
    required this.audio,
    required this.navigatorKey,
  });

  final MusicControls audio;
  final GlobalKey<NavigatorState> navigatorKey;

  Future<void> _showQueue() async {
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
            builder: (context, _) => Column(
              children: [
                const ListTile(title: Text('播放队列')),
                Expanded(
                  child: ListView.builder(
                    itemCount: audio.queue.length,
                    itemBuilder: (context, index) {
                      final item = audio.queue[index];
                      final active = audio.current?.id == item.id;
                      return ListTile(
                        selected: active,
                        leading:
                            Icon(active ? Icons.equalizer : Icons.music_note),
                        title: Text(item.name),
                        subtitle: Text(item.subtitle),
                        onTap: () {
                          Navigator.of(context).pop();
                          audio.select(index);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: audio,
        builder: (context, _) {
          final item = audio.current;
          if (item == null) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final accent = theme.colorScheme.primary;
          final length = audio.duration.inMilliseconds;
          final position = audio.position.inMilliseconds.clamp(0, length);
          final multi = audio.queue.length > 1;
          return Material(
            color: theme.colorScheme.surfaceContainerHigh,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (length > 0)
                    SizedBox(
                      height: 20,
                      child: _TrackSlider(
                        key: ValueKey(item.id),
                        position: position,
                        length: length,
                        enabled: !audio.loading,
                        onSeek: audio.seek,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 5, 12, 8),
                    child: Row(
                      children: [
                        Icon(Icons.graphic_eq_rounded, color: accent),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              Text(
                                audio.error ??
                                    (audio.loading ? '正在打开音频…' : item.subtitle),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: audio.error == null
                                      ? theme.colorScheme.onSurfaceVariant
                                      : theme.colorScheme.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (length > 0)
                          Text(
                              '${_time(Duration(milliseconds: position))} / ${_time(audio.duration)}',
                              style: theme.textTheme.bodySmall),
                        const SizedBox(width: 8),
                        IconButton(
                            tooltip: '随机播放',
                            icon: const Icon(Icons.shuffle),
                            color: audio.controller?.shuffle == true
                                ? accent
                                : null,
                            onPressed: multi ? audio.toggleShuffle : null),
                        IconButton(
                            tooltip: '上一首',
                            icon: const Icon(Icons.skip_previous_rounded),
                            onPressed: multi ? () => audio.previous() : null),
                        IconButton.filled(
                            tooltip: audio.playing ? '暂停' : '播放',
                            icon: Icon(audio.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded),
                            onPressed:
                                audio.loading ? null : () => audio.playPause()),
                        IconButton(
                            tooltip: '下一首',
                            icon: const Icon(Icons.skip_next_rounded),
                            onPressed: multi ? () => audio.next() : null),
                        IconButton(
                            tooltip: '循环播放',
                            icon: Icon(
                                audio.controller?.repeat == RepeatMode.one
                                    ? Icons.repeat_one
                                    : Icons.repeat),
                            color: audio.controller?.repeat == RepeatMode.off
                                ? null
                                : accent,
                            onPressed: audio.cycleRepeat),
                        IconButton(
                            tooltip: '播放队列',
                            icon: const Icon(Icons.queue_music),
                            onPressed: _showQueue),
                        IconButton(
                            tooltip: '停止音乐',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => audio.stop()),
                      ],
                    ),
                  ),
                ],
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
  Widget build(BuildContext context) => Slider(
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
      );
}

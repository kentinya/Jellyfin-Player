import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/video_trickplay.dart';

/// Returns the selected time only when the user explicitly confirms.
Future<Duration?> showMobileSeekPreview(
  BuildContext context, {
  required Duration position,
  required Duration duration,
  required Future<TrickplayPreviewSource?> Function() loadSource,
}) {
  if (duration <= Duration.zero) return Future.value();
  return showModalBottomSheet<Duration>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _SeekSheet(
      position: position,
      duration: duration,
      loadSource: loadSource,
    ),
  );
}

class _SeekSheet extends StatefulWidget {
  const _SeekSheet({
    required this.position,
    required this.duration,
    required this.loadSource,
  });

  final Duration position, duration;
  final Future<TrickplayPreviewSource?> Function() loadSource;

  @override
  State<_SeekSheet> createState() => _SeekSheetState();
}

class _SeekSheetState extends State<_SeekSheet> {
  late final _source = widget.loadSource();
  late final _max = widget.duration.inMilliseconds.toDouble();
  late var _value = widget.position.inMilliseconds.toDouble().clamp(0.0, _max);
  Duration get _time => Duration(milliseconds: _value.round());

  String _format(Duration time) {
    final h = time.inHours;
    final m = time.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = time.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h == 0 ? '$m:$s' : '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('进度预览', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              FutureBuilder<TrickplayPreviewSource?>(
                future: _source,
                builder: (context, snapshot) {
                  final source = snapshot.data;
                  if (source != null) {
                    return TrickplayPreview(
                        source: source, time: _time, width: 176);
                  }
                  return Text(snapshot.connectionState == ConnectionState.done
                      ? '没有可用缩略图，可按时间跳转'
                      : '正在读取缩略图…');
                },
              ),
              Slider(
                value: _value,
                max: _max,
                label: _format(_time),
                onChanged: (value) => setState(() => _value = value),
              ),
              Text('${_format(_time)} / ${_format(widget.duration)}'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(_time),
                child: const Text('跳到这里'),
              ),
            ]),
          ),
        ),
      );
}

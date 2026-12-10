import 'package:flutter/gestures.dart';
// Keep the Material import consistent with the existing Flutter application.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

bool canHideControls({required bool playing, required bool ready,
  required bool hasError, required bool held}) =>
    playing && ready && !hasError && !held;

Duration clampPlaybackPosition(Duration target, Duration duration) {
  if (target < Duration.zero || duration <= Duration.zero) return Duration.zero;
  return target > duration ? duration : target;
}

/// The two recognizers share the gesture arena: double clicks must never
/// dispatch the single-click handler before toggling playback.
class PlaybackSurfaceGestures extends StatelessWidget {
  final VoidCallback onSingleTap, onDoubleTap;
  final ValueChanged<int> onScroll;
  final ValueChanged<Offset> onPointerDown;
  const PlaybackSurfaceGestures({super.key, required this.onSingleTap,
    required this.onDoubleTap, required this.onScroll, required this.onPointerDown});

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (event) => onPointerDown(event.position),
    onPointerSignal: (event) {
      if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
        onScroll(event.scrollDelta.dy < 0 ? 1 : -1);
      }
    },
    child: GestureDetector(behavior: HitTestBehavior.opaque,
      onTap: onSingleTap, onDoubleTap: onDoubleTap, child: const SizedBox.expand()));
}

/// Preview locally during drag; seek the engine exactly once on release.
class PlaybackTimeline extends StatefulWidget {
  final Duration position, duration, offset;
  final bool enabled;
  final String Function(Duration) format;
  final ValueChanged<bool> onScrubbing;
  final ValueChanged<Duration> onSeek;
  const PlaybackTimeline({super.key, required this.position, required this.duration,
    this.offset = Duration.zero, required this.enabled, required this.format,
    required this.onScrubbing, required this.onSeek});

  @override
  State<PlaybackTimeline> createState() => _PlaybackTimelineState();
}

class _PlaybackTimelineState extends State<PlaybackTimeline> {
  double? preview;

  @override
  void didUpdateWidget(covariant PlaybackTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!widget.enabled || widget.duration <= Duration.zero) && preview != null) {
      preview = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onScrubbing(false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.duration > Duration.zero;
    final max = widget.duration.inMilliseconds > 0 ? widget.duration.inMilliseconds.toDouble() : 1.0;
    final value = (preview ?? widget.position.inMilliseconds.toDouble()).clamp(0.0, max).toDouble();
    final time = Duration(milliseconds: value.round()) + widget.offset;
    final end = widget.duration + widget.offset;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Text(widget.format(time), style: const TextStyle(fontSize: 12, color: Colors.white)),
        if (preview != null) const Padding(padding: EdgeInsets.only(left: 8),
          child: Text('跳转预览', style: TextStyle(fontSize: 11, color: Colors.white70))),
        const Spacer(),
        Text(widget.format(end), style: const TextStyle(fontSize: 12, color: Colors.white70)),
      ]),
      SliderTheme(data: SliderTheme.of(context).copyWith(
        trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14)),
        child: Slider(value: value, max: max, label: widget.format(time),
          onChangeStart: enabled ? (v) {
            setState(() => preview = v);
            widget.onScrubbing(true);
          } : null,
          onChanged: enabled ? (v) {
            if (preview == null) {
              widget.onSeek(Duration(milliseconds: v.round()));
            } else {
              setState(() => preview = v);
            }
          } : null,
          onChangeEnd: enabled ? (v) {
            if (preview != null) {
              setState(() => preview = null);
              widget.onSeek(clampPlaybackPosition(Duration(milliseconds: v.round()), widget.duration));
            }
            widget.onScrubbing(false);
          } : null)),
    ]);
  }
}

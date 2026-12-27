import 'package:flutter/gestures.dart';
// Keep the Material import consistent with the existing Flutter application.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cinema_glass.dart';
import 'video_trickplay.dart';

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
  final TrickplayPreviewSource? trickplay;
  final Color? accent;
  final CinemaGlassPalette? palette;
  const PlaybackTimeline({super.key, required this.position, required this.duration,
    this.offset = Duration.zero, required this.enabled, required this.format,
    required this.onScrubbing, required this.onSeek, this.trickplay, this.accent,
    this.palette});

  @override
  State<PlaybackTimeline> createState() => _PlaybackTimelineState();
}

class _PlaybackTimelineState extends State<PlaybackTimeline> {
  double? preview, hover;

  @override
  void didUpdateWidget(covariant PlaybackTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) hover = null;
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
    final palette = widget.palette;
    final foreground = palette?.foreground ?? Colors.white;
    final muted = palette?.muted ?? Colors.white70;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Text(widget.format(time), style: TextStyle(fontSize: 12, color: foreground)),
        if (preview != null) Padding(padding: const EdgeInsets.only(left: 8),
          child: Text('跳转预览', style: TextStyle(fontSize: 11, color: muted))),
        const Spacer(),
        Text(widget.format(end), style: TextStyle(fontSize: 12, color: muted)),
      ]),
      LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        final bubbleWidth = width < 164 ? width : 164.0;
        final pointer = preview ?? hover;
        final hoveredTime = pointer == null
            ? null
            : Duration(milliseconds: pointer.clamp(0, max).round()) + widget.offset;
        return Stack(clipBehavior: Clip.none, children: [
          MouseRegion(
            onHover: enabled ? (event) {
              final usable = width - 28;
              if (usable > 0) {
                setState(() {
                hover = ((event.localPosition.dx - 14) / usable)
                    .clamp(0.0, 1.0).toDouble() * max;
              });
              }
            } : null,
            onExit: (_) => setState(() => hover = null),
            child: SliderTheme(data: SliderTheme.of(context).copyWith(
        activeTrackColor: widget.accent,
        inactiveTrackColor: widget.accent == null ? null :
            (palette?.muted.withValues(alpha: .30) ?? Colors.white24),
        thumbColor: widget.accent,
        trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14)),
        child: Slider(value: value, max: max,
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
          ),
          if (enabled && hoveredTime != null && width > 28)
            Positioned(
              bottom: 56,
              left: (14 + (width - 28) * pointer!.clamp(0, max) / max -
                      bubbleWidth / 2).clamp(0.0, width - bubbleWidth).toDouble(),
              width: bubbleWidth,
              child: IgnorePointer(child: Column(mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.trickplay case final source?)
                    TrickplayPreview(source: source, time: hoveredTime, width: bubbleWidth),
                  DecoratedBox(
                    decoration: BoxDecoration(
                        color: palette?.surface ?? Colors.black87,
                        borderRadius: BorderRadius.circular(6)),
                    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Text(widget.format(hoveredTime),
                            style: TextStyle(fontSize: 12, color: foreground))),
                  ),
                ])),
            ),
        ]);
      }),
    ]);
  }
}

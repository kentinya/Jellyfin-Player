import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:flutter/services.dart';

import 'mobile_video_options.dart';

enum VideoGestureKind { seek, brightness, volume }

const mobileVideoSkipSeconds = 10;
const mobileVideoHoldRate = 2.0;

abstract interface class VideoGestureLevels {
  Future<double?> read(VideoGestureKind kind);
  Future<double?> write(VideoGestureKind kind, double fraction);
}

class AndroidVideoGestureLevels implements VideoGestureLevels {
  AndroidVideoGestureLevels({
    required this.current,
    this.channel =
        const MethodChannel('app.jellyfincinema/video_gesture_levels'),
  });

  final bool Function() current;
  final MethodChannel channel;
  static int _nextOwner = 0;
  final int _owner = ++_nextOwner;

  @override
  Future<double?> read(VideoGestureKind kind) =>
      _send<double>('level', kind: kind);

  @override
  Future<double?> write(VideoGestureKind kind, double fraction) =>
      _send<double>('set', kind: kind, value: fraction);

  Future<void> restore() => _send<void>('restore');

  Future<T?> _send<T>(String method,
      {VideoGestureKind? kind, double? value}) async {
    if (method != 'restore' && !current()) return null;
    try {
      return await channel.invokeMethod<T>(method, {
        'owner': _owner,
        if (kind != null) 'mode': kind.name,
        if (value != null) 'value': value,
      });
    } catch (_) {
      return null;
    }
  }
}

class MobileVideoGestureSurface extends StatefulWidget {
  const MobileVideoGestureSurface({
    super.key,
    required this.frame,
    required this.enabled,
    required this.onTap,
    required this.position,
    required this.duration,
    required this.seek,
    this.levels,
    this.current,
    this.onSpeedHold,
  });

  final Rect frame;
  final bool enabled;
  final VoidCallback onTap;
  final Duration Function() position, duration;
  final void Function(Duration) seek;
  final VideoGestureLevels? levels;
  final bool Function()? current;
  final ValueChanged<bool>? onSpeedHold;

  @override
  State<MobileVideoGestureSurface> createState() =>
      _MobileVideoGestureSurfaceState();
}

class _MobileVideoGestureSurfaceState extends State<MobileVideoGestureSurface>
    with WidgetsBindingObserver {
  Offset? _origin;
  Offset? _doubleTap;
  Rect? _frame;
  VideoGestureKind? _kind;
  Duration? _startPosition, _target;
  double? _initialLevel, _desired, _actual;
  double _verticalDelta = 0;
  bool _sending = false;
  bool _levelUnavailable = false;
  Timer? _hide;
  VoidCallback? _releaseSpeed;
  int _revision = 0;
  bool get _enabled => widget.enabled && (widget.current?.call() ?? true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant MobileVideoGestureSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        oldWidget.frame != widget.frame ||
        (_releaseSpeed != null && (widget.onSpeedHold == null || !_enabled))) {
      _clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _endSpeedHold();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clear();
    super.dispose();
  }

  void _clear() {
    _revision++;
    _hide?.cancel();
    final releaseSpeed = _releaseSpeed;
    _releaseSpeed = null;
    releaseSpeed?.call();
    _origin = null;
    _frame = null;
    _kind = null;
    _target = null;
    _startPosition = null;
    _initialLevel = _desired = _actual = null;
    _verticalDelta = 0;
    _levelUnavailable = false;
  }

  bool _inPicture(Offset point) {
    final frame = widget.frame;
    // Leave the system's back swipe strip and letterbox bars alone.
    return _enabled &&
        frame.width >= 80 &&
        frame.height >= 50 &&
        frame.deflate(18).contains(point);
  }

  void _skipOnDoubleTap() {
    final point = _doubleTap;
    _doubleTap = null;
    if (point == null || !_inPicture(point)) return;
    final seconds = point.dx < widget.frame.center.dx
        ? -mobileVideoSkipSeconds
        : mobileVideoSkipSeconds;
    widget.seek(widget.position() + Duration(seconds: seconds));
  }

  void _startSpeedHold(LongPressStartDetails details) {
    final change = widget.onSpeedHold;
    if (change == null || !_inPicture(details.localPosition)) return;
    setState(() {
      _clear();
      _releaseSpeed = () => change(false);
    });
    change(true);
  }

  void _endSpeedHold() {
    if (_releaseSpeed != null) setState(_clear);
  }

  void _start(DragStartDetails details) {
    _clear();
    if (!_inPicture(details.localPosition)) {
      setState(() {});
      return;
    }
    _origin = details.localPosition;
    _frame = widget.frame;
    _startPosition = widget.position();
    setState(() {});
  }

  void _update(DragUpdateDetails details) {
    final origin = _origin;
    final frame = _frame;
    final start = _startPosition;
    if (!_enabled || origin == null || frame == null || start == null) return;
    final delta = details.localPosition - origin;
    if (_kind == null) {
      final dx = delta.dx.abs();
      final dy = delta.dy.abs();
      if (dx >= 14 && dx >= dy * 1.25 && widget.duration() > Duration.zero) {
        _kind = VideoGestureKind.seek;
      } else if (dy >= 14 && dy >= dx * 1.25 && widget.levels != null) {
        _kind = origin.dx < frame.center.dx
            ? VideoGestureKind.brightness
            : VideoGestureKind.volume;
        unawaited(_readLevel(_kind!, _revision));
      } else {
        return;
      }
    }
    if (_kind == VideoGestureKind.seek) {
      // A full-width swipe shifts up to two minutes, not the whole film.
      final shift = (delta.dx / frame.width).clamp(-1.0, 1.0) * 120000;
      final duration = widget.duration().inMilliseconds;
      final ms = (start.inMilliseconds + shift.round()).clamp(0, duration);
      setState(() => _target = Duration(milliseconds: ms));
    } else {
      _verticalDelta = -delta.dy / (frame.height * .8);
      _updateLevel();
    }
  }

  Future<void> _readLevel(VideoGestureKind kind, int revision) async {
    final level = await widget.levels?.read(kind);
    // A very quick swipe can end before the level reply returns. Keep that
    // adjustment, but ignore any response belonging to a replaced gesture.
    if (!mounted || revision != _revision || !_enabled) return;
    if (level == null || !level.isFinite) {
      setState(() => _levelUnavailable = true);
      return;
    }
    setState(() => _initialLevel = _actual = level);
    _updateLevel();
  }

  void _updateLevel() {
    final initial = _initialLevel;
    if (initial == null) return;
    final next = (initial + _verticalDelta).clamp(
      _kind == VideoGestureKind.brightness ? .06 : 0.0,
      1.0,
    );
    _desired = next;
    unawaited(_sendLatest());
  }

  Future<void> _sendLatest() async {
    if (_sending) return;
    _sending = true;
    try {
      while (mounted && _enabled && _desired != null) {
        final kind = _kind;
        final desired = _desired!;
        final revision = _revision;
        _desired = null;
        if (kind == null || kind == VideoGestureKind.seek) break;
        // One in-flight write at a time; faster finger movement simply
        // replaces the outstanding target.
        final result = await widget.levels?.write(kind, desired);
        if (!mounted || revision != _revision || !_enabled) continue;
        setState(() {
          _actual = result;
          _levelUnavailable = result == null;
        });
      }
    } finally {
      _sending = false;
    }
  }

  void _end({required bool commit}) {
    // Pan can lose the arena to a tap/hold before a drag has started.
    if (_origin == null) return;
    final target = _target;
    final start = _startPosition;
    final kind = _kind;
    _origin = null;
    if (commit &&
        _enabled &&
        kind == VideoGestureKind.seek &&
        start != null &&
        target != null &&
        target != start) {
      widget.seek(target);
    }
    if (!commit || kind == null) {
      setState(_clear);
    } else {
      _hide = Timer(const Duration(milliseconds: 650), () {
        if (mounted) setState(_clear);
      });
    }
  }

  String? get _label {
    if (_releaseSpeed != null) return '2×';
    switch (_kind) {
      case VideoGestureKind.seek:
        final target = _target;
        final start = _startPosition;
        if (target == null || start == null) return null;
        final delta = (target - start).inSeconds;
        return '${mobilePlaybackClock(target)}  ${delta >= 0 ? '+' : '−'}${delta.abs()} 秒';
      case VideoGestureKind.brightness:
      case VideoGestureKind.volume:
        final prefix = _kind == VideoGestureKind.brightness ? '亮度' : '音量';
        if (_levelUnavailable) return '此设备无法调节$prefix';
        final value = _actual;
        return value == null ? null : '$prefix ${(value * 100).round()}%';
      case null:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    final palette = CinemaGlassPalette.of(context);
    return Stack(fit: StackFit.expand, children: [
      Listener(
        // Flutter can call the drag's onEnd after a platform pointer cancel.
        // Clear its pending seek before the recognizer receives that event.
        onPointerCancel: (_) {
          if (!mounted) return;
          _doubleTap = null;
          setState(_clear);
        },
        child: GestureDetector(
          key: const ValueKey('video-chrome-surface'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTap: widget.onTap,
          onDoubleTapDown: widget.enabled
              ? (details) => _doubleTap = details.localPosition
              : null,
          onDoubleTap: widget.enabled ? _skipOnDoubleTap : null,
          onDoubleTapCancel: widget.enabled ? () => _doubleTap = null : null,
          onLongPressStart: widget.enabled && widget.onSpeedHold != null
              ? _startSpeedHold
              : null,
          onLongPressEnd: widget.enabled && widget.onSpeedHold != null
              ? (_) => _endSpeedHold()
              : null,
          onPanStart: widget.enabled ? _start : null,
          onPanUpdate: widget.enabled ? _update : null,
          onPanEnd: widget.enabled ? (_) => _end(commit: true) : null,
          onPanCancel: widget.enabled ? () => _end(commit: false) : null,
        ),
      ),
      if (label != null)
        Positioned(
          top: widget.frame.top + (widget.frame.height * .19).clamp(16, 68),
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surface.withValues(alpha: .94),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Text(
                    label,
                    key: const ValueKey('video-gesture-indicator'),
                    style: TextStyle(
                      color: palette.foreground,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

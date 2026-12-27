import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/video_segments.dart';
import 'package:jellyfin_universal_player/video_trickplay.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_caption_style.dart';
import 'mobile_video_options.dart';
import 'mobile_video_gestures.dart';

// The title sits directly over video, so keep its high-contrast treatment
// independent of the theme used for backed controls.
const _videoInk = Color(0xFFF3F5FA);
const _videoMuted = Color(0xFFCCD3DE);
const _videoTextEdge = Shadow(blurRadius: 2, color: Colors.black87);

// Keep the time/seek panel and caption safe area in step.
const _seekRailHeight = 32.0;
const _toolsHeight = 44.0;
const _timelineBottomPadding = 2.0;

class MobileVideoChrome extends StatefulWidget {
  const MobileVideoChrome({
    super.key,
    required this.player,
    required this.title,
    required this.ready,
    required this.back,
    required this.tools,
    required this.activeSegment,
    this.eyebrow,
    this.pictureInPicture = false,
    this.enterPictureInPicture,
    this.gestureLevels,
    this.gestureCurrent,
    this.setRate,
    this.playRequested,
    this.loadPreview,
    this.showFlutterCaptions = true,
    this.secondaryText,
    this.playbackStatus,
    this.decoderPicker,
    this.hideAfter = const Duration(seconds: 4),
  });

  final Player player;
  final String title;
  final String? eyebrow;
  final bool ready, pictureInPicture;
  final VoidCallback? enterPictureInPicture;
  final VideoGestureLevels? gestureLevels;
  final bool Function()? gestureCurrent;
  final Future<void> Function(double)? setRate;
  final bool Function()? playRequested;
  final VoidCallback back;
  final List<Widget> tools;
  final VideoSegment? Function() activeSegment;
  final Future<TrickplayPreviewSource?> Function()? loadPreview;
  final Duration hideAfter;
  final ValueListenable<String>? secondaryText;
  final bool showFlutterCaptions;
  final Widget? playbackStatus, decoderPicker;

  @override
  State<MobileVideoChrome> createState() => _MobileVideoChromeState();
}

class _MobileVideoChromeState extends State<MobileVideoChrome> {
  late Duration _position;
  late Duration _duration;
  late bool _playing;
  late VideoParams _params;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  bool _shown = true;
  bool _speedHeld = false, _speedApplied = false, _changingSpeed = false;
  ({double rate, Future<void> Function(double) write})? _speedBeforeHold;
  double? _scrub;
  Future<TrickplayPreviewSource?>? _preview;

  CinemaGlassPalette get _palette => CinemaGlassPalette.of(context);
  Color _translucent(Color color, double alpha) =>
      MediaQuery.highContrastOf(context)
          ? color
          : color.withValues(alpha: alpha);
  Color get _panel =>
      _translucent(_palette.surface, _palette.isDark ? .71 : .75);
  Color get _buttonSurface =>
      _translucent(_palette.surface, _palette.isDark ? .64 : .68);

  bool get _inputCurrent =>
      widget.ready &&
      !widget.pictureInPicture &&
      widget.gestureCurrent?.call() == true &&
      ModalRoute.isCurrentOf(context) != false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_keyboardSeek);
    final player = widget.player;
    _position = player.state.position;
    _duration = player.state.duration;
    _playing = _isPlaybackActive(player.state.playing, player.state.buffering);
    _params = player.state.videoParams;
    _subscriptions.addAll([
      player.stream.position.listen((value) {
        _position = value;
        if (_shown && _scrub == null && mounted) setState(() {});
      }),
      player.stream.duration.listen((value) {
        if (mounted) setState(() => _duration = value);
      }),
      player.stream.videoParams.listen((value) {
        if (mounted) setState(() => _params = value);
      }),
      player.stream.playing.listen((value) {
        _syncPlaying(value, player.state.buffering);
      }),
      player.stream.buffering.listen((value) {
        _syncPlaying(player.state.playing, value);
      }),
      player.stream.completed.listen((_) {
        _syncPlaying(player.state.playing, player.state.buffering);
      }),
    ]);
    _arm();
  }

  bool _isPlaybackActive(bool playing, bool buffering) =>
      !widget.player.state.completed &&
      (playing || (widget.playRequested?.call() ?? buffering));

  void _syncPlaying(bool playing, bool buffering) {
    final active = _isPlaybackActive(playing, buffering);
    // The engine can briefly report neither playing nor buffering after a
    // swipe seek. Only an actual pause/completion should reveal controls.
    if (!mounted || active == _playing) return;
    setState(() {
      _playing = active;
      if (!active) _shown = true;
    });
    _arm();
  }

  @override
  void didUpdateWidget(covariant MobileVideoChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready != oldWidget.ready) {
      _shown = true;
      if (!widget.ready) _scrub = null;
      _arm();
    }
    if (widget.pictureInPicture != oldWidget.pictureInPicture) {
      _scrub = null;
      _shown = !widget.pictureInPicture;
      _arm();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_keyboardSeek);
    _holdSpeed(false);
    _timer?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  void _arm() {
    _timer?.cancel();
    if (!_shown || !_playing || !widget.ready || _scrub != null) return;
    _timer = Timer(widget.hideAfter, () {
      if (!mounted || _scrub != null) return;
      if (ModalRoute.isCurrentOf(context) == false) {
        // Keep the toolbar visible while a menu is anchored to its buttons.
        _arm();
        return;
      }
      setState(() => _shown = false);
    });
  }

  void _toggle() {
    setState(() => _shown = !_shown);
    _arm();
  }

  void _startScrub(double value) {
    _timer?.cancel();
    setState(() {
      _scrub = value;
      _preview ??= widget.loadPreview?.call();
    });
  }

  void _finishScrub(double value) {
    setState(() => _scrub = null);
    _seek(Duration(milliseconds: value.round()));
    _arm();
  }

  void _seek(Duration position) {
    if (!widget.ready || _duration <= Duration.zero) return;
    final target = Duration(
      milliseconds: position.inMilliseconds.clamp(0, _duration.inMilliseconds),
    );
    unawaited(_run(() => widget.player.seek(target)));
  }

  void _skip(int seconds) => _seek(_position + Duration(seconds: seconds));

  KeyEventResult _keyboardSeek(KeyEvent event) {
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if ((key != LogicalKeyboardKey.arrowLeft &&
            key != LogicalKeyboardKey.arrowRight) ||
        !_inputCurrent ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    // Use the same 10-second steps even when the timeline slider has focus.
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _skip(key == LogicalKeyboardKey.arrowLeft
          ? -mobileVideoSkipSeconds
          : mobileVideoSkipSeconds);
    }
    return KeyEventResult.handled;
  }

  void _holdSpeed(bool held) {
    if (_speedHeld == held) return;
    if (held) {
      final write = widget.setRate;
      if (!_inputCurrent || !_playing || write == null) return;
      _speedBeforeHold ??= (rate: widget.player.state.rate, write: write);
    }
    _speedHeld = held;
    unawaited(_syncHeldSpeed());
  }

  Future<void> _syncHeldSpeed() async {
    if (_changingSpeed) return;
    _changingSpeed = true;
    try {
      // If the finger lifts while 2× is still being applied, wait for that
      // write before restoring the previous rate.
      while (_speedHeld != _speedApplied) {
        _speedApplied = _speedHeld;
        final previous = _speedBeforeHold;
        if (previous != null && previous.rate != mobileVideoHoldRate) {
          final rate = _speedApplied ? mobileVideoHoldRate : previous.rate;
          await _run(() => previous.write(rate));
        }
      }
      if (!_speedHeld) _speedBeforeHold = null;
    } finally {
      _changingSpeed = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('播放操作未能完成，请重试。')),
        );
      }
    }
  }

  double get _aspect {
    var aspect = _params.aspect;
    if (aspect == null || !aspect.isFinite || aspect <= 0) {
      final w = _params.dw ?? _params.w;
      final h = _params.dh ?? _params.h;
      aspect = w != null && h != null && h > 0 ? w / h : 16 / 9;
    }
    if (((_params.rotate ?? 0) % 180).abs() == 90) aspect = 1 / aspect;
    return aspect.isFinite && aspect > 0 ? aspect : 16 / 9;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, bounds) {
          final width = bounds.maxWidth;
          final height = bounds.maxHeight;
          final padding = MediaQuery.paddingOf(context);
          // Video uses BoxFit.contain in the same viewport. In a tall phone,
          // attach the controls to the fitted frame instead of the device seam.
          final portrait = width < 720 && height > width;
          final imageHeight = math.min(height, width / _aspect);
          final imageWidth = math.min(width, height * _aspect);
          final frameTop = (height - imageHeight) / 2;
          final frameBottom = height - frameTop;
          final top = portrait
              ? math.max(padding.top + 10, frameTop - 78)
              : padding.top + 14;
          final bottom = portrait
              ? math.max(padding.bottom + 10, height - frameBottom - 102)
              : padding.bottom + 12;
          final gutter = portrait ? 12.0 : (width >= 820 ? 26.0 : 14.0);
          final l = padding.left + gutter;
          final r = padding.right + gutter;
          final segment =
              _scrub == null && widget.ready ? widget.activeSegment() : null;
          final center = portrait
              ? math.min(height / 2, (height - padding.bottom) * .52)
              : (padding.top + height - padding.bottom) / 2;

          if (widget.pictureInPicture) {
            return Stack(fit: StackFit.expand, children: [
              if (widget.showFlutterCaptions)
                IgnorePointer(
                  child: _PrimaryCaption(
                    player: widget.player,
                    fontSize: MobileCaptionStyle.size(imageHeight),
                    padding: const EdgeInsets.all(4),
                  ),
                ),
              if (widget.secondaryText case final cue?
                  when widget.showFlutterCaptions)
                Align(
                  alignment: Alignment.topCenter,
                  child: ValueListenableBuilder<String>(
                    valueListenable: cue,
                    builder: (_, text, __) => text.isEmpty
                        ? const SizedBox.shrink()
                        : _OutlinedCaption(
                            text,
                            fontSize: MobileCaptionStyle.size(imageHeight,
                                secondary: true),
                            maxLines: 2,
                          ),
                  ),
                ),
            ]);
          }
          // Anchor dialogue inside the fitted picture, not in the letterbox.
          final pictureCaptionInset = (imageHeight * .05).clamp(8.0, 36.0);
          final captionBottom = math.max(
            padding.bottom + 8,
            height - frameBottom + pictureCaptionInset,
          );
          final controlsClearance = bottom +
              _seekRailHeight +
              _toolsHeight +
              _timelineBottomPadding +
              8;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: MobileVideoGestureSurface(
                  frame: Rect.fromLTWH(
                    (width - imageWidth) / 2,
                    frameTop,
                    imageWidth,
                    imageHeight,
                  ),
                  enabled: _inputCurrent,
                  current: () => _inputCurrent,
                  onTap: _toggle,
                  position: () => _position,
                  duration: () => _duration,
                  seek: _seek,
                  levels: widget.gestureLevels,
                  onSpeedHold:
                      _playing && widget.setRate != null ? _holdSpeed : null,
                ),
              ),
              if (widget.showFlutterCaptions)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _PrimaryCaption(
                      player: widget.player,
                      fontSize: MobileCaptionStyle.size(imageHeight),
                      padding: EdgeInsets.fromLTRB(
                          16,
                          0,
                          16,
                          _shown && widget.ready
                              ? math.max(captionBottom, controlsClearance)
                              : captionBottom),
                    ),
                  ),
                ),
              if (widget.secondaryText case final cue?
                  when widget.showFlutterCaptions)
                Positioned(
                  top: math.max(padding.top + (portrait ? 12 : 58),
                      frameTop + (portrait ? 14 : 22)),
                  left: l + width * .09,
                  right: r + width * .09,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<String>(
                      valueListenable: cue,
                      builder: (_, text, __) => text.isEmpty
                          ? const SizedBox.shrink()
                          : Center(
                              child: _OutlinedCaption(
                                text,
                                textKey: const ValueKey('mobile-secondary-cue'),
                                fontSize: MobileCaptionStyle.size(imageHeight,
                                    secondary: true),
                                maxLines: 5,
                              ),
                            ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !_shown,
                  child: ExcludeSemantics(
                    excluding: !_shown,
                    child: AnimatedOpacity(
                      opacity: _shown ? 1 : 0,
                      duration: const Duration(milliseconds: 175),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // The buttons and timeline provide their own
                          // backing; a full-width shade would also tint captions
                          // drawn by the Media3 player underneath this layer.
                          Positioned(
                            top: top,
                            left: l,
                            right: r,
                            child: _header(),
                          ),
                          if (widget.ready) ...[
                            if (widget.playbackStatus == null)
                              Positioned(
                                top: math.max(top + 50, center - 31),
                                left: l,
                                right: r,
                                child: _transport(),
                              ),
                            Positioned(
                              bottom: bottom,
                              left: l,
                              right: r,
                              child: _timeline(),
                            ),
                            if (segment != null)
                              Positioned(
                                right: r + 4,
                                bottom: bottom + 83,
                                child: FilledButton.tonalIcon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: _panel,
                                    foregroundColor: _palette.foreground,
                                  ),
                                  onPressed: () {
                                    if (identical(
                                        segment, widget.activeSegment())) {
                                      _seek(segment.end);
                                      _arm();
                                    }
                                  },
                                  icon: const Icon(Icons.skip_next_rounded,
                                      size: 18),
                                  label: Text(segment.label),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.playbackStatus case final status?)
                Positioned(
                  top: math.min(top + 54, height * .35),
                  bottom:
                      math.min(bottom + (widget.ready ? 88 : 8), height * .40),
                  left: l,
                  right: r,
                  child: status,
                ),
            ],
          );
        },
      );

  Widget _header() => Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _roundButton(
            tooltip: '返回',
            icon: Icons.arrow_back_rounded,
            action: widget.back,
            size: 44,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((widget.eyebrow ?? '').isNotEmpty)
                  Text(
                    widget.eyebrow!,
                    style: const TextStyle(
                      color: _videoMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      shadows: [_videoTextEdge],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                Text(
                  widget.title,
                  key: const ValueKey('video-chrome-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _videoInk,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    shadows: [_videoTextEdge],
                  ),
                ),
              ],
            ),
          ),
          if (widget.decoderPicker case final picker?) ...[
            const SizedBox(width: 6),
            picker,
          ],
          if (widget.enterPictureInPicture case final enter?)
            _roundButton(
              tooltip: '画中画',
              icon: Icons.picture_in_picture_alt_rounded,
              action: enter,
              size: 44,
            ),
        ],
      );

  Widget _transport() => Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _skipButton(-mobileVideoSkipSeconds),
            const SizedBox(width: 17),
            _roundButton(
              tooltip: _playing ? '暂停' : '播放',
              icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 61,
              main: true,
              action: () {
                unawaited(_run(widget.player.playOrPause));
                _arm();
              },
            ),
            const SizedBox(width: 17),
            _skipButton(mobileVideoSkipSeconds),
          ],
        ),
      );

  Widget _skipButton(int seconds) => _roundButton(
        tooltip: '${seconds < 0 ? '后退' : '前进'} ${seconds.abs()} 秒',
        icon: seconds < 0 ? Icons.replay_10_rounded : Icons.forward_10_rounded,
        size: 45,
        action: () {
          _skip(seconds);
          _arm();
        },
      );

  Widget _timeline() {
    final max = math.max(1, _duration.inMilliseconds).toDouble();
    final value =
        (_scrub ?? _position.inMilliseconds.toDouble()).clamp(0.0, max);
    final time = Duration(milliseconds: value.round());
    return LayoutBuilder(builder: (context, layout) {
      const previewWidth = 142.0;
      final available = math.max(0.0, layout.maxWidth - previewWidth);
      final anchor = (layout.maxWidth * value / max - previewWidth / 2)
          .clamp(0.0, available);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          DecoratedBox(
            key: const ValueKey('video-chrome-timeline-glass'),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _palette.edge),
            ),
            child: Padding(
              padding:
                  const EdgeInsets.fromLTRB(6, 0, 6, _timelineBottomPadding),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 5),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 13),
                      activeTrackColor: _palette.accent,
                      inactiveTrackColor: _palette.muted.withValues(alpha: .32),
                      thumbColor: _palette.accent,
                      overlayColor: _palette.accent.withValues(alpha: .17),
                      showValueIndicator: ShowValueIndicator.never,
                    ),
                    child: SizedBox(
                      height: _seekRailHeight,
                      child: Slider(
                        key: const ValueKey('video-chrome-seek'),
                        min: 0,
                        max: max,
                        value: value,
                        semanticFormatterCallback: (v) => mobilePlaybackClock(
                          Duration(milliseconds: v.round()),
                        ),
                        onChangeStart:
                            _duration > Duration.zero ? _startScrub : null,
                        onChanged: _duration > Duration.zero
                            ? (v) {
                                // Keyboard/accessible slider adjustments may not emit
                                // the pointer start/end pair.
                                if (_scrub == null) {
                                  _seek(Duration(milliseconds: v.round()));
                                  _arm();
                                } else {
                                  setState(() => _scrub = v);
                                }
                              }
                            : null,
                        onChangeEnd:
                            _duration > Duration.zero ? _finishScrub : null,
                      ),
                    ),
                  ),
                  _toolbar(time),
                ],
              ),
            ),
          ),
          if (_scrub != null)
            Positioned(
              left: anchor,
              bottom: 82,
              child: IgnorePointer(child: _previewCard(time, previewWidth)),
            )
        ],
      );
    });
  }

  Widget _toolbar(Duration time) => Listener(
        onPointerDown: (_) => _arm(),
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              foregroundColor: _palette.foreground,
              minimumSize: const Size(44, _toolsHeight),
              iconSize: 21,
              padding: EdgeInsets.zero,
            ),
          ),
          child: Row(
            children: [
              const SizedBox(width: 9),
              Expanded(
                child: LayoutBuilder(builder: (_, bounds) {
                  final current = mobilePlaybackClock(time);
                  final duration = mobilePlaybackClock(_duration);
                  final compact = bounds.maxWidth < 104;
                  return Text(
                    compact ? '$current\n/ $duration' : '$current / $duration',
                    maxLines: compact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _palette.foreground,
                      fontSize: compact ? 10 : 12,
                      height: 1.22,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  );
                }),
              ),
              ...widget.tools,
            ],
          ),
        ),
      );

  Widget _previewCard(Duration time, double width) => Material(
        key: const ValueKey('video-chrome-preview'),
        color: _panel,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_preview case final future?)
                FutureBuilder<TrickplayPreviewSource?>(
                  future: future,
                  builder: (_, snapshot) {
                    final source = snapshot.data;
                    return source == null
                        ? const SizedBox.shrink()
                        : TrickplayPreview(
                            source: source, time: time, width: width);
                  },
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(mobilePlaybackClock(time),
                    style: TextStyle(color: _palette.foreground, fontSize: 12)),
              ),
            ],
          ),
        ),
      );

  Widget _roundButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback action,
    required double size,
    bool main = false,
  }) =>
      Material(
        color: main ? _translucent(_palette.accent, .78) : _buttonSurface,
        shape: CircleBorder(
            side: BorderSide(color: main ? Colors.transparent : _palette.edge)),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          style: IconButton.styleFrom(
              fixedSize: Size.square(size), padding: EdgeInsets.zero),
          tooltip: tooltip,
          color: main
              ? Theme.of(context).colorScheme.onPrimary
              : _palette.foreground,
          onPressed: action,
          icon: Icon(icon, size: main ? 31 : 21),
        ),
      );
}

/// Draw slot zero independently from the secondary caption.
/// MediaKit's default SubtitleView would also append the second slot below.
class _PrimaryCaption extends StatelessWidget {
  const _PrimaryCaption(
      {required this.player, required this.fontSize, this.padding});
  final EdgeInsets? padding;
  final Player player;
  final double fontSize;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<String>>(
        stream: player.stream.subtitle,
        initialData: player.state.subtitle,
        builder: (_, snapshot) {
          final main = snapshot.data?.firstOrNull?.trim() ?? '';
          if (main.isEmpty) return const SizedBox.shrink();
          return Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: padding ?? const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: _OutlinedCaption(
                main,
                textKey: const ValueKey('mobile-primary-cue'),
                fontSize: fontSize,
              ),
            ),
          );
        },
      );
}

/// Keep the fill opaque and the edge sharp without blurring thin strokes.
class _OutlinedCaption extends StatelessWidget {
  const _OutlinedCaption(this.text,
      {required this.fontSize, this.textKey, this.maxLines});

  final String text;
  final double fontSize;
  final Key? textKey;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = TextStyle(
      fontSize: fontSize,
      height: 1.25,
      fontWeight: FontWeight.w600,
    );
    Widget line(TextStyle style, {Key? key}) => Text(
          text,
          key: key,
          textAlign: TextAlign.center,
          textScaler: scaler,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
          style: style,
        );
    final edge = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = MobileCaptionStyle.stroke(scaler.scale(fontSize));
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        ExcludeSemantics(
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              line(base.copyWith(color: Colors.black)),
              line(base.copyWith(foreground: edge)),
            ],
          ),
        ),
        line(base.copyWith(color: Colors.white), key: textKey),
      ],
    );
  }
}

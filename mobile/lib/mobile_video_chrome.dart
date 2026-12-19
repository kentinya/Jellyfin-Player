import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/video_segments.dart';
import 'package:jellyfin_universal_player/video_trickplay.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'mobile_video_options.dart';
import 'mobile_video_gestures.dart';

const _ink = Color(0xFFF3F5FA);
const _muted = Color(0xFFB8C2D3);
const _accent = Color(0xFFA8CDFF);
const _panel = Color(0xDC111925);

class MobileVideoChrome extends StatefulWidget {
  const MobileVideoChrome({
    super.key,
    required this.player,
    required this.title,
    required this.ready,
    required this.fullscreen,
    required this.back,
    required this.toggleFullscreen,
    required this.tools,
    required this.activeSegment,
    this.eyebrow,
    this.pictureInPicture = false,
    this.enterPictureInPicture,
    this.gestureLevels,
    this.gestureCurrent,
    this.loadPreview,
    this.secondaryText,
    this.playbackStatus,
    this.decoderPicker,
    this.hideAfter = const Duration(seconds: 4),
  });

  final Player player;
  final String title;
  final String? eyebrow;
  final bool ready, fullscreen, pictureInPicture;
  final VoidCallback? enterPictureInPicture;
  final VideoGestureLevels? gestureLevels;
  final bool Function()? gestureCurrent;
  final VoidCallback back, toggleFullscreen;
  final List<Widget> tools;
  final VideoSegment? Function() activeSegment;
  final Future<TrickplayPreviewSource?> Function()? loadPreview;
  final Duration hideAfter;
  final ValueListenable<String>? secondaryText;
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
  double? _scrub;
  Future<TrickplayPreviewSource?>? _preview;

  @override
  void initState() {
    super.initState();
    final player = widget.player;
    _position = player.state.position;
    _duration = player.state.duration;
    _playing = player.state.playing;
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
        if (!mounted) return;
        setState(() {
          _playing = value;
          if (!value) _shown = true;
        });
        _arm();
      }),
    ]);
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
          final portrait = width < 720 && height > width && !widget.fullscreen;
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
              IgnorePointer(
                child: _PrimaryCaption(
                  player: widget.player,
                  textScale: (width / 800).clamp(.20, .55).toDouble(),
                  padding: const EdgeInsets.all(4),
                ),
              ),
              if (widget.secondaryText case final cue?)
                Align(
                  alignment: Alignment.topCenter,
                  child: ValueListenableBuilder<String>(
                    valueListenable: cue,
                    builder: (_, text, __) => text.isEmpty
                        ? const SizedBox.shrink()
                        : Text(
                            text,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              backgroundColor: Colors.black54,
                              fontSize: (width / 27).clamp(7, 13).toDouble(),
                            ),
                          ),
                  ),
                ),
            ]);
          }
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
                  enabled: widget.ready && widget.gestureCurrent != null,
                  current: widget.gestureCurrent,
                  onTap: _toggle,
                  position: () => _position,
                  duration: () => _duration,
                  seek: _seek,
                  levels: widget.gestureLevels,
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: _PrimaryCaption(
                    player: widget.player,
                    textScale: math
                        .sqrt((width * height / (1920 * 1080)).clamp(0.0, 1.0)),
                  ),
                ),
              ),
              if (widget.secondaryText case final cue?)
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
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: const Color(0xB0000000),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  child: Text(
                                    text,
                                    key: const ValueKey('mobile-secondary-cue'),
                                    textAlign: TextAlign.center,
                                    maxLines: 5,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: (width * .038)
                                          .clamp(15, 23)
                                          .toDouble(),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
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
                          if (!portrait) ...[
                            const Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: 126,
                              child: IgnorePointer(child: _Shade(top: true)),
                            ),
                            const Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              height: 138,
                              child: IgnorePointer(child: _Shade(top: false)),
                            ),
                          ],
                          Positioned(
                            top: top,
                            left: l,
                            right: r,
                            child: _header(),
                          ),
                          if (widget.decoderPicker case final picker?)
                            Positioned(
                              left: l + 4,
                              bottom: bottom + (widget.ready ? 83 : 12),
                              child: picker,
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
                  bottom: math.min(bottom + (widget.ready ? 88 : 8),
                      height * .40),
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
                      color: _muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      shadows: [Shadow(blurRadius: 8, color: Colors.black)],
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
                    color: _ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(blurRadius: 10, color: Colors.black)],
                  ),
                ),
              ],
            ),
          ),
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
            _roundButton(
              tooltip: '后退 10 秒',
              icon: Icons.replay_10_rounded,
              size: 45,
              action: () {
                _seek(_position - const Duration(seconds: 10));
                _arm();
              },
            ),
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
            _roundButton(
              tooltip: '前进 10 秒',
              icon: Icons.forward_10_rounded,
              size: 45,
              action: () {
                _seek(_position + const Duration(seconds: 10));
                _arm();
              },
            ),
          ],
        ),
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
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0x24FFFFFF)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 2),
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
                      activeTrackColor: _accent,
                      inactiveTrackColor: const Color(0x447A8AA2),
                      thumbColor: _accent,
                      overlayColor: const Color(0x30A8CDFF),
                      showValueIndicator: ShowValueIndicator.never,
                    ),
                    child: SizedBox(
                      height: 32,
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
              foregroundColor: _ink,
              minimumSize: const Size(44, 44),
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
                      color: _muted,
                      fontSize: compact ? 10 : 12,
                      height: 1.22,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  );
                }),
              ),
              ...widget.tools,
              IconButton(
                tooltip: widget.fullscreen ? '退出全屏' : '全屏',
                icon: Icon(widget.fullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded),
                onPressed: widget.toggleFullscreen,
              ),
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
                    style: const TextStyle(color: _ink, fontSize: 12)),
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
        color: main ? const Color(0xEAF3F5FA) : const Color(0x90111925),
        shape: CircleBorder(
            side: BorderSide(
                color: main ? Colors.transparent : const Color(0x36FFFFFF))),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          style: IconButton.styleFrom(
              fixedSize: Size.square(size), padding: EdgeInsets.zero),
          tooltip: tooltip,
          color: main ? const Color(0xFF111925) : _ink,
          onPressed: action,
          icon: Icon(icon, size: main ? 31 : 21),
        ),
      );
}

/// Keep the default primary subtitle appearance, but only draw slot zero.
/// MediaKit's default SubtitleView would also append the second slot below.
class _PrimaryCaption extends StatelessWidget {
  const _PrimaryCaption(
      {required this.player, required this.textScale, this.padding});
  final EdgeInsets? padding;
  final Player player;
  final double textScale;
  static const _defaults = SubtitleViewConfiguration();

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
              padding: padding ?? _defaults.padding,
              child: Text(
                main,
                key: const ValueKey('mobile-primary-cue'),
                style: _defaults.style,
                textAlign: _defaults.textAlign,
                textScaler: TextScaler.linear(textScale),
              ),
            ),
          );
        },
      );
}

class _Shade extends StatelessWidget {
  const _Shade({required this.top});
  final bool top;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: top ? Alignment.topCenter : Alignment.bottomCenter,
            end: top ? Alignment.bottomCenter : Alignment.topCenter,
            colors: const [Color(0xAA060910), Color(0x00060910)],
          ),
        ),
      );
}

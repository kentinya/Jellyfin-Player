import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;

import 'cinema_appearance.dart';
import 'cinema_glass.dart';
import 'cinema_palette.dart';
import 'playback_controls.dart';
import 'queue_controller.dart';
import 'video_trickplay.dart';

class VideoPlaybackHeader extends StatelessWidget {
  const VideoPlaybackHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.playMethod,
    required this.usingTranscode,
    required this.canControl,
    required this.onBack,
    required this.onInfo,
    this.loadingNotice,
    this.isAudio = false,
  });

  final String title, subtitle;
  final String? playMethod;
  final bool usingTranscode, canControl;
  final VoidCallback onBack, onInfo;
  final Widget? loadingNotice;
  final bool isAudio;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final heading = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: isAudio ? Colors.white : palette.foreground,
                    fontSize: isAudio ? 20 : 16,
                    fontWeight: FontWeight.w700)),
          ),
          if (loadingNotice != null) loadingNotice!,
        ]),
        if (subtitle.isNotEmpty)
          Text(subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: isAudio ? Colors.white70 : palette.muted,
                  fontSize: 12)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Row(children: [
        _headerSurface(
          _playerRoundButton(Icons.arrow_back_rounded, '返回', onBack,
              themed: !isAudio),
          enabled: !isAudio,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: _headerSurface(
              Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: isAudio ? 4 : 12, vertical: 6),
                child: heading,
              ),
              enabled: !isAudio,
            ),
          ),
        ),
        if (playMethod != null)
          _statusPill(
            context,
            playMethod!,
            usingTranscode
                ? Icons.swap_horiz_rounded
                : Icons.high_quality_rounded,
            themed: !isAudio,
          ),
        const SizedBox(width: 8),
        _headerSurface(
          _playerRoundButton(Icons.info_outline_rounded, '播放信息 (I)', onInfo,
              enabled: canControl, themed: !isAudio),
          enabled: !isAudio,
        ),
      ]),
    );
  }
}

typedef PlaybackControlSignal<T> = ({Stream<T> stream, T initial});

typedef PlaybackAudioQueueControls = ({
  bool shuffle,
  RepeatMode repeat,
  VoidCallback onPrevious,
  VoidCallback onShuffle,
  VoidCallback onRepeat,
  VoidCallback onQueue,
});

enum DesktopPlaybackTool {
  queue,
  episode,
  audio,
  subtitle,
  speed,
  output,
  settings
}

/// Presentation only: the page owns the engine, shortcuts, visibility and
/// windows. Stream updates here rebuild only the control that reads them.
class VideoPlaybackControlBar extends StatelessWidget {
  const VideoPlaybackControlBar({
    super.key,
    required this.ready,
    required this.error,
    required this.syncError,
    required this.canControl,
    required this.isAudio,
    required this.isEpisode,
    required this.fullscreen,
    required this.timelineKey,
    required this.timelineOffset,
    required this.position,
    required this.duration,
    required this.playing,
    required this.volumeStream,
    required this.readVolume,
    required this.format,
    required this.onSeek,
    required this.onScrubbing,
    required this.onVolume,
    required this.onAdjustingVolume,
    required this.onRetry,
    required this.onRewind,
    required this.onForward,
    required this.onTogglePlaying,
    required this.onMute,
    required this.onNext,
    required this.onChooseEpisode,
    required this.onChooseAudioTrack,
    required this.onChooseSubtitleTrack,
    required this.onSettings,
    required this.onFullscreen,
    this.onSpeed,
    this.onOutput,
    this.audioQueue,
    this.trickplay,
    this.toolKeys = const {},
  });

  final Map<DesktopPlaybackTool, Key> toolKeys;
  final bool ready, canControl, isAudio, isEpisode, fullscreen;
  final String? error, syncError;
  final Key timelineKey;
  final Duration timelineOffset;
  final PlaybackControlSignal<Duration> position, duration;
  final PlaybackControlSignal<bool> playing;
  final Stream<double> volumeStream;
  final double Function() readVolume;
  final String Function(Duration) format;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onVolume;
  final ValueChanged<bool> onScrubbing, onAdjustingVolume;
  final VoidCallback onRetry,
      onRewind,
      onForward,
      onTogglePlaying,
      onMute,
      onNext;
  final VoidCallback? onChooseEpisode, onSpeed, onOutput;
  final VoidCallback onChooseAudioTrack,
      onChooseSubtitleTrack,
      onSettings,
      onFullscreen;
  final PlaybackAudioQueueControls? audioQueue;
  final TrickplayPreviewSource? trickplay;

  Widget _playButton() => StreamBuilder<bool>(
        key: const ValueKey('video-transport-playing'),
        stream: playing.stream,
        initialData: playing.initial,
        builder: (context, snapshot) {
          final palette = CinemaGlassPalette.of(context);
          return IconButton.filled(
            tooltip: snapshot.data == true ? '暂停 (Space)' : '播放 (Space)',
            style: IconButton.styleFrom(
              backgroundColor: isAudio
                  ? Colors.white
                  : _chromeTint(context, palette.accent, .78),
              foregroundColor: isAudio
                  ? CinemaPalette.background
                  : palette.theme.colorScheme.onPrimary,
              disabledBackgroundColor: isAudio
                  ? Colors.white24
                  : palette.muted.withValues(alpha: .24),
              minimumSize: Size.square(isAudio ? 48 : 44),
            ),
            onPressed: canControl ? onTogglePlaying : null,
            icon: Icon(
              snapshot.data == true
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              size: 26,
            ),
          );
        },
      );

  Widget _round(IconData icon, String tooltip, VoidCallback? onPressed,
          {bool enabled = true, DesktopPlaybackTool? tool}) =>
      _playerRoundButton(icon, tooltip, onPressed,
          enabled: enabled, themed: !isAudio, key: toolKeys[tool]);

  Widget _transport({bool centerPlay = false}) {
    final queue = audioQueue;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (centerPlay && isEpisode) const SizedBox(width: 40),
      if (queue != null)
        _round(Icons.skip_previous_rounded, '上一首', queue.onPrevious,
            enabled: canControl),
      _round(Icons.replay_10_rounded, '快退 10 秒 (←)', onRewind,
          enabled: canControl),
      _playButton(),
      _round(Icons.forward_10_rounded, '快进 10 秒 (→)', onForward,
          enabled: canControl),
      if (isEpisode || queue != null)
        _round(Icons.skip_next_rounded, isAudio ? '下一首' : '下一集', onNext,
            enabled: canControl),
    ]);
  }

  Widget _volume({required bool showSlider}) => StreamBuilder<double>(
        stream: volumeStream,
        initialData: readVolume(),
        builder: (context, snapshot) {
          final palette = CinemaGlassPalette.of(context);
          final volume =
              (snapshot.data ?? readVolume()).clamp(0.0, 100.0).toDouble();
          return Row(mainAxisSize: MainAxisSize.min, children: [
            _round(
              volume == 0
                  ? Icons.volume_off_rounded
                  : volume < 50
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
              volume == 0 ? '取消静音 (M)' : '静音 (M)',
              onMute,
              enabled: canControl,
            ),
            if (showSlider)
              SizedBox(
                width: isAudio ? 80 : 86,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: isAudio ? null : palette.accent,
                    inactiveTrackColor:
                        isAudio ? null : palette.muted.withValues(alpha: .30),
                    thumbColor: isAudio ? null : palette.accent,
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 5),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 12),
                  ),
                  child: Slider(
                    value: volume,
                    max: 100,
                    label: '${volume.round()}%',
                    onChanged: canControl ? onVolume : null,
                    onChangeStart: (_) => onAdjustingVolume(true),
                    onChangeEnd: (_) => onAdjustingVolume(false),
                  ),
                ),
              ),
          ]);
        },
      );

  Widget _tools() {
    final queue = audioQueue;
    return Wrap(alignment: WrapAlignment.end, children: [
      if (queue != null) ...[
        _round(Icons.shuffle_rounded, queue.shuffle ? '关闭随机播放' : '随机播放',
            queue.onShuffle),
        _round(
            queue.repeat == RepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            '循环：${queue.repeat.name}',
            queue.onRepeat),
        _round(Icons.queue_music_rounded, '播放队列', queue.onQueue,
            enabled: canControl, tool: DesktopPlaybackTool.queue),
      ],
      if (isEpisode)
        _round(Icons.video_library_outlined, '选集 (E)', onChooseEpisode,
            enabled: canControl, tool: DesktopPlaybackTool.episode),
      _round(Icons.audiotrack_rounded, '音轨', onChooseAudioTrack,
          enabled: canControl, tool: DesktopPlaybackTool.audio),
      if (!isAudio)
        _round(Icons.subtitles_rounded, '字幕', onChooseSubtitleTrack,
            enabled: canControl, tool: DesktopPlaybackTool.subtitle),
      if (onSpeed != null)
        _round(Icons.speed_rounded, '播放速度', onSpeed,
            enabled: canControl, tool: DesktopPlaybackTool.speed),
      if (onOutput != null)
        _round(Icons.tune_rounded, '播放输出', onOutput,
            enabled: canControl, tool: DesktopPlaybackTool.output),
      _round(Icons.settings_outlined, '播放设置', onSettings,
          enabled: canControl, tool: DesktopPlaybackTool.settings),
      _round(
          fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
          fullscreen ? '退出全屏 (Esc)' : '全屏 (F / F11)',
          onFullscreen),
    ]);
  }

  Widget _actionRow() => LayoutBuilder(builder: (context, bounds) {
        if (isAudio) {
          return Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                _transport(),
                const SizedBox(width: 8),
                _volume(showSlider: true),
              ]),
              _tools(),
            ],
          );
        }
        final wideLayout = onSpeed != null || onOutput != null ? 780 : 680;
        final controls = bounds.maxWidth >= wideLayout
            ? Row(children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _volume(showSlider: true),
                  ),
                ),
                _transport(centerPlay: true),
                Expanded(
                  child:
                      Align(alignment: Alignment.centerRight, child: _tools()),
                ),
              ])
            : SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 2,
                  children: [
                    _transport(),
                    _volume(showSlider: true),
                    _tools(),
                  ],
                ),
              );
        return IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              fixedSize: const Size.square(40),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
          ),
          child: controls,
        );
      });

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final contents = Column(mainAxisSize: MainAxisSize.min, children: [
      if (isAudio && !ready && error == null)
        const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(minHeight: 2)),
      if (error != null)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(children: [
            Expanded(
              child: Text('播放遇到问题：$error',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isAudio
                        ? Colors.redAccent
                        : palette.theme.colorScheme.error,
                  )),
            ),
            TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('重试')),
          ]),
        ),
      if (syncError != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(syncError!,
              style: TextStyle(
                  color: isAudio ? Colors.amberAccent : palette.warning)),
        ),
      StreamBuilder<Duration>(
        stream: position.stream,
        initialData: position.initial,
        builder: (context, positionSnapshot) => StreamBuilder<Duration>(
          stream: duration.stream,
          initialData: duration.initial,
          builder: (context, durationSnapshot) => PlaybackTimeline(
            key: timelineKey,
            position: positionSnapshot.data ?? Duration.zero,
            duration: durationSnapshot.data ?? Duration.zero,
            offset: timelineOffset,
            trickplay: trickplay,
            accent: isAudio ? null : palette.accent,
            palette: isAudio ? null : palette,
            enabled: canControl,
            format: format,
            onScrubbing: onScrubbing,
            onSeek: onSeek,
          ),
        ),
      ),
      _actionRow(),
    ]);
    if (isAudio) {
      return Container(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x55000000), Color(0xE8101117)],
          ),
        ),
        child: contents,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: DesktopPlaybackGlass(
            key: const ValueKey('desktop-video-timeline-glass'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              child: contents,
            ),
          ),
        ),
      ),
    );
  }
}

Widget _headerSurface(Widget child, {required bool enabled}) => enabled
    ? DesktopPlaybackGlass(
        radius: 24, darkOpacity: .64, lightOpacity: .70, child: child)
    : child;

Widget _statusPill(BuildContext context, String label, IconData icon,
    {required bool themed}) {
  final palette = CinemaGlassPalette.of(context);
  final contents = Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon,
          size: 13,
          color: themed ? palette.accent : CinemaPalette.libraryAccent),
      const SizedBox(width: 6),
      Text(label,
          style: TextStyle(
              fontSize: 10, color: themed ? palette.muted : Colors.white70)),
    ]),
  );
  return themed
      ? _headerSurface(contents, enabled: true)
      : DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xE321262D),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12),
          ),
          child: contents,
        );
}

Widget _playerRoundButton(
        IconData icon, String tooltip, VoidCallback? onPressed,
        {bool enabled = true, required bool themed, Key? key}) =>
    Builder(builder: (context) {
      final palette = CinemaGlassPalette.of(context);
      return IconButton(
        key: key,
        tooltip: tooltip,
        onPressed: enabled ? onPressed : null,
        style: IconButton.styleFrom(
            foregroundColor: themed ? palette.foreground : Colors.white70,
            disabledForegroundColor:
                themed ? palette.muted.withValues(alpha: .48) : Colors.white24),
        icon: Icon(icon, size: 21),
      );
    });

Color _chromeTint(BuildContext context, Color color, double alpha) =>
    MediaQuery.highContrastOf(context) ? color : color.withValues(alpha: alpha);

/// Local tint only. A Windows native video surface lives behind Flutter and
/// cannot safely be sampled by a Flutter backdrop filter.
class DesktopPlaybackGlass extends StatelessWidget {
  const DesktopPlaybackGlass({
    super.key,
    required this.child,
    this.radius = 20,
    this.darkOpacity = .73,
    this.lightOpacity = .77,
  });

  final Widget child;
  final double radius, darkOpacity, lightOpacity;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    return Material(
      elevation: 0,
      color: _chromeTint(context, palette.surface,
          palette.isDark ? darkOpacity : lightOpacity),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color:
              MediaQuery.highContrastOf(context) ? palette.muted : palette.edge,
        ),
      ),
      child: child,
    );
  }
}

class DesktopPlaybackPanel extends StatelessWidget {
  const DesktopPlaybackPanel({
    super.key,
    required this.child,
    this.width = 356,
    this.maxHeight = 426,
    this.anchor,
  });

  final Widget child;
  final double width, maxHeight;

  /// Trigger bounds in this popup route's viewport.
  final Rect? anchor;

  @override
  Widget build(BuildContext context) {
    final height = math.min(maxHeight, MediaQuery.sizeOf(context).height * .72);
    final panel = DesktopPlaybackGlass(
      key: const ValueKey('desktop-video-panel-glass'),
      radius: 14,
      darkOpacity: .83,
      lightOpacity: .88,
      child: SizedBox(
        width: width,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: child,
        ),
      ),
    );
    return CinemaThemed(
      child: anchor == null
          ? Dialog(
              alignment: Alignment.centerRight,
              insetPadding: const EdgeInsets.all(14),
              constraints: BoxConstraints(maxWidth: width),
              backgroundColor: Colors.transparent,
              elevation: 0,
              child: panel,
            )
          : Semantics(
              scopesRoute: true,
              explicitChildNodes: true,
              role: SemanticsRole.dialog,
              child: CustomSingleChildLayout(
                delegate: _ToolbarPanelLayout(anchor!, width, height),
                child: RepaintBoundary(child: panel),
              ),
            ),
    );
  }
}

class _ToolbarPanelLayout extends SingleChildLayoutDelegate {
  const _ToolbarPanelLayout(this.anchor, this.width, this.height);

  final Rect anchor;
  final double width, height;
  static const _gap = 8.0;
  static const _edge = 14.0;

  static double _above(Size size, Rect anchor) =>
      (anchor.top - _gap - _edge).clamp(0, size.height).toDouble();
  static double _below(Size size, Rect anchor) =>
      (size.height - anchor.bottom - _gap - _edge)
          .clamp(0, size.height)
          .toDouble();

  bool _opensAbove(Size size) =>
      _above(size, anchor) >= math.min(height, _below(size, anchor));

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final available =
        _opensAbove(size) ? _above(size, anchor) : _below(size, anchor);
    return BoxConstraints(
      maxWidth: math.min(width, math.max(0, size.width - _edge * 2)),
      maxHeight: math.min(height, available),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
        (anchor.right - childSize.width)
            .clamp(_edge, math.max(_edge, size.width - _edge - childSize.width))
            .toDouble(),
        (_opensAbove(size)
                ? anchor.top - _gap - childSize.height
                : anchor.bottom + _gap)
            .clamp(
                _edge, math.max(_edge, size.height - _edge - childSize.height))
            .toDouble(),
      );

  @override
  bool shouldRelayout(_ToolbarPanelLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      width != oldDelegate.width ||
      height != oldDelegate.height;
}

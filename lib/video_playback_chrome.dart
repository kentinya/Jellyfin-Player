// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;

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
  });

  final String title, subtitle;
  final String? playMethod;
  final bool usingTranscode, canControl;
  final VoidCallback onBack, onInfo;
  final Widget? loadingNotice;

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Row(children: [
        _playerRoundButton(Icons.arrow_back_rounded, '返回', onBack),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w700))),
            if (loadingNotice != null) loadingNotice!,
          ]),
          if (subtitle.isNotEmpty)
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ])),
        if (playMethod != null)
          _statusPill(
              playMethod!,
              usingTranscode
                  ? Icons.swap_horiz_rounded
                  : Icons.high_quality_rounded),
        const SizedBox(width: 8),
        _playerRoundButton(Icons.info_outline_rounded, '播放信息 (I)', onInfo,
            enabled: canControl),
      ]));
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
    this.audioQueue,
    this.trickplay,
  });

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
  final VoidCallback? onChooseEpisode;
  final VoidCallback onChooseAudioTrack,
      onChooseSubtitleTrack,
      onSettings,
      onFullscreen;
  final PlaybackAudioQueueControls? audioQueue;
  final TrickplayPreviewSource? trickplay;

  @override
  Widget build(BuildContext context) {
    final audioQueue = this.audioQueue;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
      decoration: const BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x55000000), Color(0xE8101117)])),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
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
                        style: const TextStyle(color: Colors.redAccent))),
                TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重试')),
              ])),
        if (syncError != null)
          Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(syncError!,
                  style: const TextStyle(color: Colors.amberAccent))),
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
                    enabled: canControl,
                    format: format,
                    onScrubbing: onScrubbing,
                    onSeek: onSeek))),
        const SizedBox(height: 2),
        SizedBox(
            width: double.infinity,
            child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 4,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (audioQueue != null)
                      _playerRoundButton(Icons.skip_previous_rounded, '上一首',
                          audioQueue.onPrevious,
                          enabled: canControl),
                    _playerRoundButton(
                        Icons.replay_10_rounded, '快退 10 秒 (←)', onRewind,
                        enabled: canControl),
                    StreamBuilder<bool>(
                        stream: playing.stream,
                        initialData: playing.initial,
                        builder: (context, snapshot) => IconButton.filled(
                            tooltip: snapshot.data == true
                                ? '暂停 (Space)'
                                : '播放 (Space)',
                            style: IconButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: CinemaPalette.background,
                                disabledBackgroundColor: Colors.white24,
                                minimumSize: const Size(48, 48)),
                            onPressed: canControl ? onTogglePlaying : null,
                            icon: Icon(
                                snapshot.data == true
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 27))),
                    _playerRoundButton(
                        Icons.forward_10_rounded, '快进 10 秒 (→)', onForward,
                        enabled: canControl),
                    if (isEpisode || audioQueue != null)
                      _playerRoundButton(Icons.skip_next_rounded,
                          isAudio ? '下一首' : '下一集', onNext,
                          enabled: canControl),
                    const SizedBox(width: 8),
                    StreamBuilder<double>(
                        stream: volumeStream,
                        initialData: readVolume(),
                        builder: (context, snapshot) {
                          final volume = (snapshot.data ?? readVolume())
                              .clamp(0.0, 100.0)
                              .toDouble();
                          return Row(mainAxisSize: MainAxisSize.min, children: [
                            _playerRoundButton(
                                volume == 0
                                    ? Icons.volume_off_rounded
                                    : volume < 50
                                        ? Icons.volume_down_rounded
                                        : Icons.volume_up_rounded,
                                volume == 0 ? '取消静音 (M)' : '静音 (M)',
                                onMute,
                                enabled: canControl),
                            SizedBox(
                                width: 80,
                                child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        thumbShape: const RoundSliderThumbShape(
                                            enabledThumbRadius: 5),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                                overlayRadius: 12)),
                                    child: Slider(
                                        value: volume,
                                        max: 100,
                                        label: '${volume.round()}%',
                                        onChanged: canControl ? onVolume : null,
                                        onChangeStart: (_) =>
                                            onAdjustingVolume(true),
                                        onChangeEnd: (_) =>
                                            onAdjustingVolume(false)))),
                          ]);
                        }),
                  ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (audioQueue != null) ...[
                      _playerRoundButton(
                          Icons.shuffle_rounded,
                          audioQueue.shuffle ? '关闭随机播放' : '随机播放',
                          audioQueue.onShuffle),
                      _playerRoundButton(
                          audioQueue.repeat == RepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          '循环：${audioQueue.repeat.name}',
                          audioQueue.onRepeat),
                      _playerRoundButton(
                          Icons.queue_music_rounded, '播放队列', audioQueue.onQueue,
                          enabled: canControl),
                    ],
                    if (isEpisode)
                      _playerRoundButton(Icons.video_library_outlined, '选集 (E)',
                          onChooseEpisode,
                          enabled: canControl),
                    _playerRoundButton(
                        Icons.audiotrack_rounded, '音轨', onChooseAudioTrack,
                        enabled: canControl),
                    if (!isAudio)
                      _playerRoundButton(
                          Icons.subtitles_rounded, '字幕', onChooseSubtitleTrack,
                          enabled: canControl),
                    _playerRoundButton(
                        Icons.settings_outlined, '播放设置', onSettings,
                        enabled: canControl),
                    const SizedBox(width: 4),
                    _playerRoundButton(
                        fullscreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                        fullscreen ? '退出全屏 (Esc)' : '全屏 (F / F11)',
                        onFullscreen),
                  ]),
                ])),
      ]),
    );
  }
}

Widget _statusPill(String label, IconData icon) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
          color: Colors.black45,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: CinemaPalette.accent),
        const SizedBox(width: 6),
        Text(label,
            style: const TextStyle(fontSize: 10, color: Colors.white70)),
      ]),
    );

Widget _playerRoundButton(
        IconData icon, String tooltip, VoidCallback? onPressed,
        {bool enabled = true}) =>
    IconButton(
      tooltip: tooltip,
      onPressed: enabled ? onPressed : null,
      style: IconButton.styleFrom(
          foregroundColor: Colors.white70,
          disabledForegroundColor: Colors.white24),
      icon: Icon(icon, size: 21),
    );

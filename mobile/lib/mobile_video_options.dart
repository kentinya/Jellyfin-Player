import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/video_chapters.dart';
import 'package:jellyfin_universal_player/video_segments.dart';

import 'mobile_player_panel.dart';
import 'mobile_playback_smoothness.dart';

const mobilePlaybackRates = <double>[.5, .75, 1, 1.25, 1.5, 1.75, 2];

String mobilePlaybackClock(Duration value) {
  final seconds = value.inSeconds;
  final mm = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final ss = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600 ? '${seconds ~/ 3600}:$mm:$ss' : '$mm:$ss';
}

class MobileVideoOptionsButton extends StatelessWidget {
  const MobileVideoOptionsButton({
    super.key,
    required this.readRate,
    required this.setRate,
    required this.readChapters,
    required this.readDiagnostics,
    required this.currentPosition,
    required this.readSegment,
    required this.seekTo,
    this.showSeekPreview,
    this.readSmoothness,
    this.setAudioDelay,
  });

  final double Function() readRate;
  final Future<void> Function(double) setRate;
  final Future<List<VideoChapter>> Function() readChapters;
  final Future<Map<String, String>> Function() readDiagnostics;
  final Duration Function() currentPosition;
  final VideoSegment? Function() readSegment;
  final Future<void> Function(Duration) seekTo;
  final Future<void> Function(BuildContext)? showSeekPreview;
  final Future<MobilePlaybackSmoothness?> Function()? readSmoothness;
  final Future<bool> Function(int)? setAudioDelay;

  Future<T?> _sheet<T>(BuildContext context, List<Widget> children) =>
      showMobilePlayerPanel<T>(
        context,
        heightFactor: .77,
        builder: (_) => ListView(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          children: children,
        ),
      );

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '播放设置',
        icon: const Icon(Icons.settings_outlined),
        onPressed: () async {
          final nav = Navigator.of(context, rootNavigator: true);
          // Fullscreen control widgets are disposed when their timer elapses.
          // Keep the root navigator instead of their short-lived context.
          final surface = nav.context;
          final segment = readSegment();
          final currentRate = readRate();
          final choice = await _sheet<String>(surface, [
            const _OptionsTitle('播放设置'),
            ListTile(
              leading: const Icon(Icons.speed_rounded),
              title: const Text('播放速度'),
              trailing: Text('${_rateLabel(currentRate)}×'),
              onTap: () => nav.pop('rate'),
            ),
            ListTile(
              leading: const Icon(Icons.bookmarks_outlined),
              title: const Text('影片章节'),
              onTap: () => nav.pop('chapters'),
            ),
            if (showSeekPreview != null)
              ListTile(
                leading: const Icon(Icons.photo_outlined),
                title: const Text('进度预览'),
                onTap: () => nav.pop('preview'),
              ),
            if (segment != null)
              ListTile(
                leading: const Icon(Icons.skip_next_rounded),
                title: Text(segment.label),
                trailing: Text(mobilePlaybackClock(segment.end)),
                onTap: () => nav.pop('skip'),
              ),
            if (readSmoothness != null)
              ListTile(
                leading: const Icon(Icons.monitor_heart_outlined),
                title: const Text('播放流畅度'),
                onTap: () => nav.pop('smoothness'),
              ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('播放诊断'),
              onTap: () => nav.pop('diagnostics'),
            ),
          ]);
          if (!surface.mounted || choice == null) return;
          try {
            if (choice == 'rate') {
              final rate = await _sheet<double>(surface, [
                const _OptionsTitle('播放速度'),
                for (final rate in mobilePlaybackRates)
                  Builder(builder: (sheet) {
                    final active = (currentRate - rate).abs() < .001;
                    return ListTile(
                      title: Text('${_rateLabel(rate)}×'),
                      selected: active,
                      trailing: active ? const Icon(Icons.check_rounded) : null,
                      onTap: () => Navigator.pop(sheet, rate),
                    );
                  }),
              ]);
              if (surface.mounted && rate != null) await setRate(rate);
            } else if (choice == 'chapters') {
              final chapters = readChapters();
              final result = await _sheet<Duration>(surface, [
                const _OptionsTitle('影片章节'),
                FutureBuilder<List<VideoChapter>>(
                  future: chapters,
                  builder: (sheet, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final entries = snapshot.data ?? const <VideoChapter>[];
                    if (entries.isEmpty) {
                      return const ListTile(title: Text('当前片源没有可用章节'));
                    }
                    final position = currentPosition();
                    final current = entries
                        .lastIndexWhere((chapter) => chapter.start <= position);
                    return Column(
                      children: [
                        for (final (index, chapter) in entries.indexed)
                          ListTile(
                            title: Text(chapter.title),
                            selected: current == index,
                            trailing: Text(mobilePlaybackClock(chapter.start)),
                            onTap: () => Navigator.pop(sheet, chapter.start),
                          ),
                      ],
                    );
                  },
                ),
              ]);
              if (surface.mounted && result != null) await seekTo(result);
            } else if (choice == 'preview') {
              await showSeekPreview?.call(surface);
            } else if (choice == 'skip' && segment != null) {
              if (identical(segment, readSegment())) await seekTo(segment.end);
            } else if (choice == 'smoothness' && readSmoothness != null) {
              await showMobilePlayerPanel<void>(
                surface,
                builder: (_) => MobileSmoothnessPanel(
                  read: readSmoothness!,
                  setDelay: setAudioDelay,
                ),
              );
            } else if (choice == 'diagnostics') {
              final data = readDiagnostics();
              await _sheet<void>(surface, [
                const _OptionsTitle('播放诊断'),
                FutureBuilder<Map<String, String>>(
                  future: data,
                  builder: (_, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return Column(
                      children: [
                        for (final entry
                            in (snapshot.data ?? const <String, String>{})
                                .entries)
                          ListTile(
                              title: Text(entry.key),
                              subtitle: Text(entry.value)),
                      ],
                    );
                  },
                ),
              ]);
            }
          } catch (_) {
            if (surface.mounted) {
              ScaffoldMessenger.maybeOf(surface)?.showSnackBar(
                const SnackBar(content: Text('播放设置未能完成，请重试。')),
              );
            }
          }
        },
      );

  static String _rateLabel(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(1)
      : value.toString();
}

class _OptionsTitle extends StatelessWidget {
  const _OptionsTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
      );
}

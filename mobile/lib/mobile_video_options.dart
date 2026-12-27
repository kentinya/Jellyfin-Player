import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_chapters.dart';
import 'package:jellyfin_universal_player/video_segments.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_session.dart';

import 'mobile_diagnostics_panel.dart';
import 'mobile_media_info.dart';
import 'mobile_player_panel.dart';
import 'mobile_picture_panel.dart';
import 'mobile_picture_quality.dart';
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
    this.readMediaInfo,
    required this.currentPosition,
    required this.readSegment,
    required this.seekTo,
    this.showSeekPreview,
    this.readSmoothness,
    this.setAudioDelay,
    this.pictureQuality,
    this.toneMapping,
  });

  final double Function() readRate;
  final Future<void> Function(double) setRate;
  final Future<List<VideoChapter>> Function() readChapters;
  final Future<Map<String, String>> Function() readDiagnostics;
  final PlaybackPlan? Function()? readMediaInfo;
  final Duration Function() currentPosition;
  final VideoSegment? Function() readSegment;
  final Future<void> Function(Duration) seekTo;
  final Future<void> Function(BuildContext, MobilePlayerAnchor?)?
      showSeekPreview;
  final Future<MobilePlaybackSmoothness?> Function()? readSmoothness;
  final Future<bool> Function(int)? setAudioDelay;
  final MobilePictureQuality? Function()? pictureQuality;
  final VideoToneMappingSession? Function()? toneMapping;

  Widget _option(IconData icon, String name, VoidCallback select,
          [String? value]) =>
      Builder(builder: (context) {
        final palette = CinemaGlassPalette.of(context);
        return ListTile(
          dense: true,
          minTileHeight: 44,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          minLeadingWidth: 18,
          leading: Icon(icon, size: 19, color: palette.muted),
          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: value == null
              ? Icon(Icons.chevron_right_rounded,
                  size: 17, color: palette.muted)
              : Text(value, style: TextStyle(color: palette.accent)),
          onTap: select,
        );
      });

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '播放设置',
        icon: const Icon(Icons.settings_outlined),
        onPressed: () async {
          final anchor = MobilePlayerAnchor.capture(context);
          final nav = Navigator.of(context, rootNavigator: true);
          // Keep the navigator when fullscreen's control timer hides the gear.
          final surface = nav.context;
          final segment = readSegment();
          final rate = readRate();
          final choice = await showMobilePlayerPanel<String>(
            surface,
            anchor: anchor,
            title: '播放设置',
            icon: Icons.settings_outlined,
            builder: (sheet) => ListView(
              primary: false,
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(5, 0, 5, 7),
              children: [
                _option(Icons.speed_rounded, '播放速度', () => nav.pop('rate'),
                    '${_rateLabel(rate)}×'),
                _option(Icons.bookmarks_outlined, '影片章节',
                    () => nav.pop('chapters')),
                if (showSeekPreview != null)
                  _option(
                      Icons.photo_outlined, '进度预览', () => nav.pop('preview')),
                if (segment != null)
                  _option(Icons.skip_next_rounded, segment.label,
                      () => nav.pop('skip'), mobilePlaybackClock(segment.end)),
                if (pictureQuality != null)
                  _option(Icons.tune_rounded, '画质', () => nav.pop('picture')),
                if (readMediaInfo != null)
                  _option(Icons.description_outlined, '媒体信息',
                      () => nav.pop('media-info')),
                _option(Icons.info_outline_rounded, '播放诊断',
                    () => nav.pop('diagnostics')),
                if (readSmoothness != null)
                  _option(Icons.monitor_heart_outlined, '播放流畅度',
                      () => nav.pop('smoothness')),
              ],
            ),
          );
          if (!surface.mounted || choice == null) return;
          try {
            if (choice == 'rate') {
              final chosen = await showMobilePlayerPanel<double>(
                surface,
                anchor: anchor,
                title: '播放速度',
                icon: Icons.speed_rounded,
                builder: (sheet) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(13, 0, 13, 14),
                  child: LayoutBuilder(
                      builder: (_, bounds) => Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final option in mobilePlaybackRates)
                                SizedBox(
                                  width: (bounds.maxWidth - 18) / 4,
                                  child: _rateButton(sheet, option, rate),
                                ),
                            ],
                          )),
                ),
              );
              if (surface.mounted && chosen != null) await setRate(chosen);
            } else if (choice == 'chapters') {
              final chapters = readChapters();
              final result = await showMobilePlayerPanel<Duration>(
                surface,
                anchor: anchor,
                title: '影片章节',
                icon: Icons.bookmarks_outlined,
                builder: (sheet) => FutureBuilder<List<VideoChapter>>(
                  future: chapters,
                  builder: (_, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.all(18),
                        child: LinearProgressIndicator(minHeight: 2),
                      );
                    }
                    final entries = snapshot.data ?? const <VideoChapter>[];
                    if (entries.isEmpty) {
                      return const ListTile(
                          dense: true, title: Text('当前片源没有可用章节'));
                    }
                    final position = currentPosition();
                    final current = entries
                        .lastIndexWhere((chapter) => chapter.start <= position);
                    return ListView.builder(
                      primary: false,
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(5, 0, 5, 8),
                      itemCount: entries.length,
                      itemBuilder: (_, index) {
                        final chapter = entries[index];
                        return ListTile(
                          dense: true,
                          minTileHeight: 44,
                          selected: current == index,
                          title: Text(chapter.title,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          leading: Icon(
                              current == index
                                  ? Icons.play_arrow_rounded
                                  : Icons.bookmark_border_rounded,
                              size: 17),
                          minLeadingWidth: 18,
                          trailing: Text(mobilePlaybackClock(chapter.start)),
                          onTap: () => Navigator.pop(sheet, chapter.start),
                        );
                      },
                    );
                  },
                ),
              );
              if (surface.mounted && result != null) await seekTo(result);
            } else if (choice == 'preview') {
              await showSeekPreview?.call(surface, anchor);
            } else if (choice == 'skip' && segment != null) {
              if (identical(segment, readSegment())) await seekTo(segment.end);
            } else if (choice == 'smoothness' && readSmoothness != null) {
              await showMobilePlayerPanel<void>(
                surface,
                anchor: anchor,
                title: '播放流畅度',
                icon: Icons.monitor_heart_outlined,
                builder: (_) => MobileSmoothnessPanel(
                  read: readSmoothness!,
                  setDelay: setAudioDelay,
                ),
              );
            } else if (choice == 'picture') {
              await showMobilePlayerPanel<void>(
                surface,
                anchor: anchor,
                title: '画质',
                icon: Icons.tune_rounded,
                builder: (_) => MobilePicturePanel(
                  tuning: pictureQuality?.call(),
                  toneMapping: toneMapping?.call(),
                ),
              );
            } else if (choice == 'media-info') {
              final plan = readMediaInfo?.call();
              await showMobilePlayerPanel<void>(
                surface,
                anchor: anchor,
                title: '媒体信息',
                icon: Icons.description_outlined,
                builder: (_) => MobileMediaInfoPanel(plan: plan),
              );
            } else if (choice == 'diagnostics') {
              await showMobileDiagnostics(surface,
                  anchor: anchor, read: readDiagnostics);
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

  Widget _rateButton(BuildContext sheet, double option, double current) {
    final active = (current - option).abs() < .001;
    final palette = CinemaGlassPalette.of(sheet);
    return Semantics(
      selected: active,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          minimumSize: const Size(40, 44),
          backgroundColor: active
              ? palette.accent.withValues(alpha: .16)
              : palette.selection,
          foregroundColor: active ? palette.accent : palette.muted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        onPressed: () => Navigator.pop(sheet, option),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('${_rateLabel(option)}×'),
        ),
      ),
    );
  }

  static String _rateLabel(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(1)
      : value.toString();
}

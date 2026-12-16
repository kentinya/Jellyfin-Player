import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:media_kit/media_kit.dart';

/// Shows tracks reported by the open media, never guessed from Jellyfin
/// indices. Selection is local to this player and doesn't reopen the media.
class MobileTrackButton extends StatelessWidget {
  const MobileTrackButton({
    super.key,
    required this.available,
    required this.selected,
    required this.selectAudio,
    required this.selectSubtitle,
  });

  final Tracks Function() available;
  final Track Function() selected;
  final Future<void> Function(AudioTrack) selectAudio;
  final Future<void> Function(SubtitleTrack) selectSubtitle;

  Future<void> _choose(BuildContext context) async {
    final tracks = available();
    final current = selected();
    final audio = _audio(tracks);
    final subtitles = _subtitles(tracks);
    final result = await showModalBottomSheet<Object>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .76,
        child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              const _Title('音轨'),
              if (audio.isEmpty)
                const ListTile(title: Text('没有检测到内封音轨'))
              else ...[
                _option(
                    sheet, AudioTrack.auto(), '自动', current.audio.id == 'auto'),
                for (final (index, track) in audio.indexed)
                  _option(
                    sheet,
                    track,
                    trackName(
                        title: track.title,
                        language: track.language,
                        fallback: '音轨 ${index + 1}'),
                    track.id == current.audio.id,
                    details: trackDetails(
                        codec: track.codec,
                        channels: track.channels,
                        isDefault: track.isDefault == true),
                  ),
              ],
              const Divider(height: 24),
              const _Title('字幕'),
              _option(sheet, SubtitleTrack.no(), '关闭字幕',
                  current.subtitle.id == 'no'),
              if (subtitles.isEmpty)
                const ListTile(title: Text('这部片没有可选的内封字幕'))
              else ...[
                _option(sheet, SubtitleTrack.auto(), '自动选择字幕',
                    current.subtitle.id == 'auto'),
                for (final (index, track) in subtitles.indexed)
                  _option(
                    sheet,
                    track,
                    trackName(
                        title: track.title,
                        language: track.language,
                        fallback: '字幕 ${index + 1}'),
                    track.id == current.subtitle.id,
                    details: trackDetails(
                        codec: track.codec, isDefault: track.isDefault == true),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || result == null) return;
    try {
      if (result is AudioTrack &&
          (result.id == 'auto' || _audio(available()).contains(result))) {
        await selectAudio(result);
      } else if (result is SubtitleTrack &&
          (!isRealTrack(result.id) ||
              _subtitles(available()).contains(result))) {
        await selectSubtitle(result);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('未能切换轨道，请重试。')),
        );
      }
    }
  }

  static List<AudioTrack> _audio(Tracks tracks) => tracks.audio
      .where((track) => isRealTrack(track.id) && !track.uri)
      .toSet()
      .toList();

  static List<SubtitleTrack> _subtitles(Tracks tracks) => tracks.subtitle
      .where((track) => isRealTrack(track.id) && !track.uri && !track.data)
      .toSet()
      .toList();

  static Widget _option(
    BuildContext sheet,
    Object value,
    String title,
    bool selected, {
    String details = '',
  }) =>
      ListTile(
        title: Text(title),
        subtitle: details.isEmpty ? null : Text(details),
        selected: selected,
        trailing: selected ? const Icon(Icons.check_rounded) : null,
        onTap: () => Navigator.of(sheet).pop(value),
      );

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '音轨与字幕',
        icon: const Icon(Icons.subtitles_outlined),
        onPressed: () => _choose(context),
      );
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleLarge),
      );
}

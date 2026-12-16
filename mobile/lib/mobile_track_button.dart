import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:media_kit/media_kit.dart';

enum MobileTrackKind { audio, subtitle }

/// Shows tracks reported by the open media, never guessed from Jellyfin
/// indices. Selection is local to this player and doesn't reopen the media.
class MobileTrackButton extends StatelessWidget {
  const MobileTrackButton({
    super.key,
    required this.kind,
    required this.available,
    required this.selected,
    required this.selectAudio,
    required this.selectSubtitle,
    this.serverSubtitles,
    this.activeServerSubtitle,
    this.selectServerSubtitle,
  });

  final MobileTrackKind kind;
  final Tracks Function() available;
  final Track Function() selected;
  final Future<void> Function(AudioTrack) selectAudio;
  final Future<void> Function(SubtitleTrack) selectSubtitle;
  final List<ExternalSubtitle> Function()? serverSubtitles;
  final ExternalSubtitle? Function()? activeServerSubtitle;
  final Future<void> Function(ExternalSubtitle)? selectServerSubtitle;

  bool get _audioMenu => kind == MobileTrackKind.audio;
  String get _label => _audioMenu ? '音轨' : '字幕';

  Future<void> _choose(BuildContext context) async {
    final root = Navigator.of(context, rootNavigator: true);
    final notifications = ScaffoldMessenger.maybeOf(context);
    final tracks = available();
    final current = selected();
    final audio = _audio(tracks);
    final subtitles = _subtitles(tracks);
    final external = serverSubtitles?.call() ?? const [];
    final activeExternal = activeServerSubtitle?.call();
    final subtitleExternalActive = activeExternal != null;
    final result = await _showCompactMenu<Object>(
      context,
      title: _label,
      entries: (sheet) => _audioMenu
          ? [
              if (audio.isEmpty)
                const ListTile(dense: true, title: Text('没有检测到内封音轨'))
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
            ]
          : [
              _option(sheet, SubtitleTrack.no(), '关闭字幕',
                  !subtitleExternalActive && current.subtitle.id == 'no'),
              if (subtitles.isEmpty && external.isEmpty)
                const ListTile(dense: true, title: Text('这部片没有可选的内封字幕')),
              if (subtitles.isNotEmpty) ...[
                _option(sheet, SubtitleTrack.auto(), '自动选择字幕',
                    !subtitleExternalActive && current.subtitle.id == 'auto'),
                for (final (index, track) in subtitles.indexed)
                  _option(
                    sheet,
                    track,
                    trackName(
                        title: track.title,
                        language: track.language,
                        fallback: '字幕 ${index + 1}'),
                    !subtitleExternalActive && track.id == current.subtitle.id,
                    details: trackDetails(
                        codec: track.codec, isDefault: track.isDefault == true),
                  ),
              ],
              if (external.isNotEmpty && selectServerSubtitle != null) ...[
                const Divider(height: 12),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: Text('服务器外挂字幕',
                      style: Theme.of(sheet).textTheme.labelSmall),
                ),
                for (final subtitle in external)
                  _option(sheet, subtitle, subtitle.label,
                      subtitle.uri == activeExternal?.uri),
              ],
            ],
    );
    if (!root.mounted || result == null) return;
    try {
      if (_audioMenu &&
          result is AudioTrack &&
          (result.id == 'auto' || _audio(available()).contains(result))) {
        await selectAudio(result);
      } else if (!_audioMenu &&
          result is SubtitleTrack &&
          (!isRealTrack(result.id) ||
              _subtitles(available()).contains(result))) {
        await selectSubtitle(result);
      } else if (!_audioMenu &&
          result is ExternalSubtitle &&
          (serverSubtitles?.call().any((s) => s.uri == result.uri) ?? false)) {
        await selectServerSubtitle?.call(result);
      }
    } catch (_) {
      if (notifications?.mounted == true) {
        notifications!.showSnackBar(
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
        dense: true,
        minTileHeight: 44,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: details.isEmpty
            ? null
            : Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
        selected: selected,
        trailing: selected ? const Icon(Icons.check_rounded) : null,
        onTap: () => Navigator.of(sheet).pop(value),
      );

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: _label,
        icon: Icon(
            _audioMenu ? Icons.graphic_eq_rounded : Icons.subtitles_outlined),
        onPressed: () => _choose(context),
      );
}

Future<T?> _showCompactMenu<T>(
  BuildContext context, {
  required String title,
  required List<Widget> Function(BuildContext) entries,
}) {
  final size = MediaQuery.sizeOf(context);
  final wide = size.width >= 720 || size.width > size.height;
  Widget content(BuildContext sheet) => ConstrainedBox(
        key: const ValueKey('mobile-compact-track-menu'),
        constraints:
            BoxConstraints(maxHeight: size.height * (wide ? .62 : .46)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 14, right: 3, top: 2),
              child: Row(children: [
                Expanded(
                  child:
                      Text(title, style: Theme.of(sheet).textTheme.titleMedium),
                ),
                IconButton(
                  tooltip: '关闭选择面板',
                  icon: const Icon(Icons.close_rounded, size: 19),
                  onPressed: () => Navigator.pop(sheet),
                ),
              ]),
            ),
            Flexible(
              child: ListView(
                primary: false,
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(3, 0, 3, 5),
                children: entries(sheet),
              ),
            ),
          ],
        ),
      );
  if (!wide) {
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: false,
      builder: (sheet) => SafeArea(top: false, child: content(sheet)),
    );
  }
  final scheme = Theme.of(context).colorScheme;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x39000000),
    transitionDuration: const Duration(milliseconds: 145),
    transitionBuilder: (_, animation, __, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (sheet, _, __) => SafeArea(
      minimum: const EdgeInsets.fromLTRB(14, 8, 24, 94),
      child: Align(
        alignment: Alignment.bottomRight,
        child: Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          elevation: 8,
          child: SizedBox(
            width: (size.width * .31).clamp(245, 308).toDouble(),
            child: content(sheet),
          ),
        ),
      ),
    ),
  );
}

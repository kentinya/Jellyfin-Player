import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_secondary_subtitle.dart';
import 'mobile_player_panel.dart';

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
    this.pickLocalSubtitle,
    this.activeLocalSubtitle,
    this.secondary,
  });

  final MobileTrackKind kind;
  final Tracks Function() available;
  final Track Function() selected;
  final Future<void> Function(AudioTrack) selectAudio;
  final Future<void> Function(SubtitleTrack) selectSubtitle;
  final List<ExternalSubtitle> Function()? serverSubtitles;
  final ExternalSubtitle? Function()? activeServerSubtitle;
  final Future<void> Function(ExternalSubtitle)? selectServerSubtitle;
  final Future<void> Function()? pickLocalSubtitle;
  final String? Function()? activeLocalSubtitle;
  final MobileSecondarySelector? secondary;
  static const _secondMenu = ValueKey('secondary-menu');
  static const _localPicker = ValueKey('local-subtitle-picker');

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
    final local = activeLocalSubtitle?.call();
    final subtitleExternalActive = activeExternal != null || local != null;
    final anchor = MobilePlayerAnchor.capture(context);
    final result = await _showCompactMenu<Object>(
      context,
      title: _label,
      anchor: anchor,
      headerAction: _audioMenu && audio.isNotEmpty
          ? (sheet) => IconButton(
                tooltip: current.audio.id == 'no' ? '恢复音轨' : '关闭音轨',
                icon: Icon(current.audio.id == 'no' ? Icons.volume_up_outlined :
                    Icons.volume_off_outlined, size: 19),
                onPressed: () => Navigator.pop(sheet,
                    current.audio.id == 'no' ? AudioTrack.auto() : AudioTrack.no()),
              )
          : null,
      entries: (sheet) => _audioMenu
          ? [
              if (audio.isEmpty)
                const ListTile(dense: true, title: Text('当前没有可选的本地音轨'))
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
              if (secondary != null)
                _option(sheet, _secondMenu, '第二条字幕', false),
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
              if (pickLocalSubtitle != null)
                _option(sheet, _localPicker, '选择本地字幕', local != null,
                    details: local ?? ''),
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
      if (result == _secondMenu && context.mounted) {
        await _chooseSecondary(context, anchor);
      } else if (!_audioMenu && result == _localPicker) {
        await pickLocalSubtitle?.call();
      } else if (_audioMenu &&
          result is AudioTrack &&
          (result.id == 'auto' || result.id == 'no' ||
              _audio(available()).contains(result))) {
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

  Future<void> _chooseSecondary(BuildContext context, MobilePlayerAnchor? anchor) async {
    final controller = secondary;
    if (controller == null) return;
    final options = await controller.options();
    if (!context.mounted) return;
    if (options == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('请先选一条主字幕。')),
      );
      return;
    }
    final choice = await _showCompactMenu<Object>(
      context,
      title: '第二条字幕',
      anchor: anchor,
      entries: (sheet) => [
        _option(
            sheet,
            'no',
            '关闭第二条字幕',
            options.activeId == 'no' &&
                options.activeExternal == null &&
                options.activeLocal == null),
        if (options.tracks.isEmpty && options.external.isEmpty)
          const ListTile(dense: true, title: Text('没有其他可用的文本字幕')),
        for (final (index, track) in options.tracks.indexed)
          _option(
            sheet,
            track.id,
            trackName(
                title: track.title,
                language: track.language,
                fallback: '字幕 ${index + 1}'),
            options.activeId == track.id,
            details: trackDetails(codec: track.codec, isDefault: false),
          ),
        if (options.localPicker)
          _option(sheet, _localPicker, '选择本地字幕', options.activeLocal != null,
              details: options.activeLocal ?? ''),
        if (options.external.isNotEmpty) ...[
          const Divider(height: 12),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Text('服务器外挂字幕', style: Theme.of(sheet).textTheme.labelSmall),
          ),
          for (final subtitle in options.external)
            _option(sheet, subtitle, subtitle.label,
                subtitle.uri == options.activeExternal?.uri),
        ],
      ],
    );
    if (choice == null) return;
    if (choice == _localPicker) {
      await controller.selectLocal(); // Cancelling the system picker is normal.
      return;
    }
    final applied = choice is ExternalSubtitle
        ? await controller.selectExternal(choice)
        : await controller.select(choice as String);
    if (!applied) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('未能确认第二条字幕已切换。')),
      );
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
  required MobilePlayerAnchor? anchor,
  Widget Function(BuildContext)? headerAction,
  required List<Widget> Function(BuildContext) entries,
}) {
  Widget content(BuildContext sheet) => Column(
        key: const ValueKey('mobile-compact-track-menu'),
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
              if (headerAction != null) headerAction(sheet),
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
      );
  Widget glass(BuildContext sheet, BorderRadius radius, Widget child) {
    final scheme = Theme.of(sheet).colorScheme;
    final highContrast = MediaQuery.highContrastOf(sheet);
    final dark = scheme.brightness == Brightness.dark;
    // Bound the blur to the sheet: do not dim or blur the rest of the video.
    // The tint bounds contrast without reading back video frames or guessing color.
    final panel = Material(
      color: highContrast
          ? scheme.surface
          : scheme.surface.withValues(alpha: dark ? .73 : .83),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      child: child,
    );
    return ClipRRect(
      borderRadius: radius,
      child: highContrast
          ? panel
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 13, sigmaY: 13),
              child: panel,
            ),
    );
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 135),
    transitionBuilder: (_, animation, __, child) => SlideTransition(
      position: animation.drive(
        Tween(begin: const Offset(0, .012), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOut)),
      ),
      child: child,
    ),
    pageBuilder: (sheet, _, __) => LayoutBuilder(
      builder: (sheet, constraints) {
        final size = constraints.biggest;
        final child = glass(sheet, BorderRadius.circular(16), content(sheet));
        if (anchor == null) {
          return SafeArea(
            minimum: const EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.bottomRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 242, maxHeight: 232),
                child: child,
              ),
            ),
          );
        }
        return anchor.place(sheet, constraints, child,
          maxWidth: size.width >= 720 || size.width > size.height ? 270 : 242,
          maxHeight: 232,
        );
      },
    ),
  );
}

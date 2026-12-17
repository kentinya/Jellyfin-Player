import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_secondary_subtitle.dart';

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
        await _chooseSecondary(context);
      } else if (!_audioMenu && result == _localPicker) {
        await pickLocalSubtitle?.call();
      } else if (_audioMenu &&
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

  Future<void> _chooseSecondary(BuildContext context) async {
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
  required List<Widget> Function(BuildContext) entries,
}) {
  final overlay = Navigator.of(context, rootNavigator: true).overlay;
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
        final padding = MediaQuery.viewPaddingOf(sheet);
        final target = context.mounted ? context.findRenderObject() : null;
        final overlayBox = overlay?.context.findRenderObject();
        final rect = target is RenderBox && target.attached && target.hasSize
            ? target.localToGlobal(Offset.zero, ancestor: overlayBox) &
                target.size
            : Rect.fromCenter(
                center: size.center(Offset.zero), width: 0, height: 0);
        final xMin = padding.left + 12;
        final xMax = math.max(xMin, size.width - padding.right - 12);
        final yMin = padding.top + 10;
        final yMax = math.max(yMin, size.height - padding.bottom - 10);
        final width = math.min(
          size.width >= 720 || size.width > size.height ? 270.0 : 242.0,
          xMax - xMin,
        );
        final left = (rect.right + 8 - width).clamp(xMin, xMax - width);
        // Keep clear of the progress slider directly above the toolbar row.
        final above = (rect.top - 38).clamp(yMin, yMax);
        final below = (rect.bottom + 8).clamp(yMin, yMax);
        final aboveRoom = above - yMin;
        final belowRoom = yMax - below;
        final openAbove = aboveRoom >= 176 || aboveRoom >= belowRoom;
        return Stack(
          children: [
            Positioned(
              left: left,
              top: openAbove ? null : below,
              bottom: openAbove ? size.height - above : null,
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.min(232.0, openAbove ? aboveRoom : belowRoom),
                ),
                child: glass(sheet, BorderRadius.circular(16), content(sheet)),
              ),
            ),
          ],
        );
      },
    ),
  );
}

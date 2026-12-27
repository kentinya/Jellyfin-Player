import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cinema_appearance.dart';
import 'cinema_glass.dart';
import 'jellyfin_api.dart';
import 'track_labels.dart';

Future<void> showDesktopMediaInfo(
  BuildContext context, {
  required JellyfinApi api,
  required JellyfinItem item,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return navigator.push(RawDialogRoute<void>(
    barrierColor: Colors.black54,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
    pageBuilder: (_, __, ___) => themes.wrap(SafeArea(
      child: DesktopMediaInfoDialog(api: api, item: item),
    )),
    transitionBuilder: (_, animation, __, child) => reduceMotion
        ? child
        : ScaleTransition(
            key: const ValueKey('desktop-media-info-expand'),
            scale: animation.drive(Tween(begin: .93, end: 1.0)
                .chain(CurveTween(curve: Curves.easeInOut))),
            child: RepaintBoundary(child: child),
          ),
  ));
}

class DesktopMediaInfoDialog extends StatefulWidget {
  const DesktopMediaInfoDialog(
      {super.key, required this.api, required this.item});

  final JellyfinApi api;
  final JellyfinItem item;

  @override
  State<DesktopMediaInfoDialog> createState() => _DesktopMediaInfoDialogState();
}

class _DesktopMediaInfoDialogState extends State<DesktopMediaInfoDialog> {
  late Future<List<PlaybackPlan>> _sources =
      widget.api.fetchMediaSpecifications(widget.item);
  int _selected = 0;

  @override
  Widget build(BuildContext context) =>
      CinemaThemed(child: Builder(builder: _buildDialog));

  Widget _buildDialog(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    return AlertDialog(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: palette.edge),
      ),
      title: const Text('媒体信息'),
      content: SizedBox(
        width: 580,
        height: math.min(486.0, MediaQuery.sizeOf(context).height * .58),
        child: FutureBuilder<List<PlaybackPlan>>(
          future: _sources,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                  child: TextButton(
                onPressed: () => setState(() {
                  _selected = 0;
                  _sources = widget.api.fetchMediaSpecifications(widget.item);
                }),
                child: const Text('媒体信息读取失败，重试'),
              ));
            }
            final sources = snapshot.data ?? const <PlaybackPlan>[];
            if (sources.isEmpty) {
              return const Center(child: Text('服务器未报告媒体信息'));
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sources.length > 1)
                  DropdownButton<int>(
                    isExpanded: true,
                    value: _selected,
                    onChanged: (value) {
                      if (value != null) setState(() => _selected = value);
                    },
                    items: [
                      for (final (index, source) in sources.indexed)
                        DropdownMenuItem(
                          value: index,
                          child: Text('版本 ${index + 1} · ${source.displayName}',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    key: ValueKey(_selected),
                    child: DesktopMediaDetails(source: sources[_selected]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class DesktopMediaDetails extends StatelessWidget {
  const DesktopMediaDetails({super.key, required this.source});

  final PlaybackPlan source;

  static String? _bitrate(int? rate) => rate != null && rate > 0
      ? '${(rate / 1000000).toStringAsFixed(2)} Mbps'
      : null;

  static String? _duration(int? ticks) {
    if (ticks == null || ticks <= 0) return null;
    final duration = Duration(microseconds: ticks ~/ 10);
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${duration.inHours}:${twoDigits(duration.inMinutes.remainder(60))}'
        ':${twoDigits(duration.inSeconds.remainder(60))}';
  }

  static String? _size(int? bytes) {
    if (bytes == null || bytes <= 0) return null;
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  static String _describeTrack(MediaTrackInfo track) => [
        track.codec?.toUpperCase(),
        track.profile,
        localizedLanguage(track.language),
        if (track.type == 'Video') ...[
          if (track.width != null && track.height != null)
            '${track.width} × ${track.height}',
          if (track.frameRate != null)
            '${track.frameRate!.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} fps',
          track.isHdr
              ? track.hdrLabel
              : track.videoRangeType ?? track.videoRange,
          track.colorPrimaries,
          track.colorTransfer,
        ],
        if (track.type == 'Audio') ...[
          if (track.channelCount != null) '${track.channelCount} 声道',
          track.channelLayout,
          if (track.sampleRate != null) '${track.sampleRate} Hz',
        ],
        if (track.bitDepth != null) '${track.bitDepth} bit',
        _bitrate(track.bitRate),
        if (track.type == 'Subtitle' && track.isExternal != null)
          track.isExternal! ? '外挂' : '内嵌',
        if (track.isDefault == true) '默认',
        if (track.isForced == true) '强制',
      ].whereType<String>().where((part) => part.trim().isNotEmpty).join(' · ');

  @override
  Widget build(BuildContext context) {
    final metadata = [
      ('片源', source.name),
      ('封装', source.container?.toUpperCase()),
      ('时长', _duration(source.runTimeTicks ?? source.item.runTimeTicks)),
      ('大小', _size(source.sizeBytes)),
      ('总码率', _bitrate(source.bitrate)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in metadata)
          if (value != null && value.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text('$label  $value'),
            ),
        for (final (type, label) in const [
          ('Video', '视频轨'),
          ('Audio', '音轨'),
          ('Subtitle', '字幕轨'),
        ]) ...[
          const SizedBox(height: 12),
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          if (!source.tracks.any((track) => track.type == type))
            const Text('服务器未报告'),
          for (final (index, track)
              in source.tracks.where((track) => track.type == type).indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(track.title?.isNotEmpty == true
                    ? '$label ${index + 1} · ${track.title}'
                    : '$label ${index + 1}'),
                subtitle: Text(_describeTrack(track)),
              ),
            ),
        ],
      ],
    );
  }
}

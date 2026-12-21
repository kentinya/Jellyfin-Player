// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cinema_palette.dart';
import 'desktop_media_info.dart';
import 'episode_browser.dart';
import 'jellyfin_api.dart';
import 'video_playback_route.dart';

const _bg = CinemaPalette.background;
const _panel = CinemaPalette.panel;
const _accent = CinemaPalette.accent;
const _line = CinemaPalette.line;
const _muted = CinemaPalette.muted;

/// Callbacks provided by the app. Detail and episode pages do not own a player.
class MediaDetailActions {
  const MediaDetailActions({required this.videoPage, required this.playMusic});

  final Widget Function(JellyfinApi api, JellyfinItem item) videoPage;
  final void Function(
      JellyfinApi api, JellyfinItem item, List<JellyfinItem> queue) playMusic;
}

class _CollectionPage extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  const _CollectionPage({
    required this.api,
    required this.item,
    required this.actions,
  });
  final MediaDetailActions actions;
  @override
  State<_CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<_CollectionPage> {
  late final Future<List<JellyfinItem>> future =
      widget.api.children(widget.item);
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.item.name), backgroundColor: _bg),
        body: widget.item.type == 'Season'
            ? EpisodeBrowser(
                api: widget.api,
                load: () => widget.api.children(widget.item),
                onSelect: (episode) => Navigator.of(context).push(
                    VideoPlaybackRoute(
                        builder: (_) =>
                            widget.actions.videoPage(widget.api, episode))))
            : FutureBuilder<List<JellyfinItem>>(
                future: future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(child: Text('加载失败：${snapshot.error}'));
                  }
                  final children = snapshot.data ?? [];
                  if (children.isEmpty) {
                    return const Center(child: Text('这里暂时没有内容'));
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.all(24),
                    itemCount: children.length,
                    itemBuilder: (context, index) {
                      final item = children[index];
                      return Card(
                          color: _panel,
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 8),
                            leading: Icon(
                                item.type == 'Audio'
                                    ? Icons.music_note
                                    : item.playable
                                        ? Icons.play_circle_outline
                                        : Icons.folder_open,
                                color: _accent),
                            title: Text(item.name),
                            subtitle: Text(item.subtitle,
                                style: const TextStyle(color: Colors.white54)),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              if (item.isAudio) {
                                widget.actions
                                    .playMusic(widget.api, item, children);
                              } else {
                                Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                        builder: (_) => DetailPage(
                                            api: widget.api,
                                            item: item,
                                            actions: widget.actions)));
                              }
                            },
                          ));
                    },
                  );
                }),
      );
}

class DetailPage extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  const DetailPage({
    super.key,
    required this.api,
    required this.item,
    required this.actions,
  });
  final MediaDetailActions actions;
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  late Future<JellyfinItem> detail = widget.api.fetchDetail(widget.item.id);

  Future<void> _play(JellyfinItem item) async {
    await Navigator.of(context).push(VideoPlaybackRoute(
        builder: (_) => widget.actions.videoPage(widget.api, item)));
    if (!mounted) return;
    final updated = widget.api.fetchDetail(item.id);
    setState(() {
      detail = updated;
    });
  }

  Widget _mediaDetail(JellyfinItem item, bool offline) {
    final episode = item.type == 'Episode';
    final duration = item.runTimeTicks == null
        ? null
        : (item.runTimeTicks! / 600000000).round();
    final position = item.resumeAt;
    final progress = item.hasResume && (item.runTimeTicks ?? 0) > 0
        ? (item.playbackPositionTicks / item.runTimeTicks!)
            .clamp(0.0, 1.0)
            .toDouble()
        : null;
    final details = <String>[
      if (episode) item.subtitle,
      if (item.year != null) '${item.year}',
      if (duration != null) '$duration 分钟',
      if (item.communityRating != null && item.communityRating! > 0)
        '评分 ${item.communityRating!.toStringAsFixed(1)}',
    ];
    return SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
          height: 340,
          child: Stack(fit: StackFit.expand, children: [
            const ColoredBox(color: _panel),
            Image.network(
                widget.api.backdropUrl(item.seriesId ?? item.id).toString(),
                headers: widget.api.mediaHeaders,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => Image.network(
                    widget.api.imageUrl(item.id, width: 960).toString(),
                    headers: widget.api.mediaHeaders,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stack) =>
                        const ColoredBox(color: _panel))),
            const DecoratedBox(
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x44101115), Color(0x80101115), _bg],
                        stops: [0, .40, 1]))),
            Positioned(
                left: 32,
                right: 32,
                bottom: 24,
                child:
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                          width: episode ? 236 : 140,
                          height: episode ? 133 : 210,
                          child: Image.network(
                              widget.api
                                  .imageUrl(item.id, width: 600)
                                  .toString(),
                              headers: widget.api.mediaHeaders,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stack) =>
                                  const ColoredBox(
                                      color: _panel,
                                      child: Icon(Icons.movie_outlined,
                                          size: 42))))),
                  const SizedBox(width: 24),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                        if (episode && item.seriesName?.isNotEmpty == true)
                          Text(item.seriesName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: _accent,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15)),
                        const SizedBox(height: 6),
                        Text(item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                height: 1.15)),
                        const SizedBox(height: 12),
                        Text(
                            details.isEmpty
                                ? item.subtitle
                                : details.join('  ·  '),
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 13)),
                        const SizedBox(height: 18),
                        Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: _bg,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 24, vertical: 14)),
                                  onPressed: () => _play(item),
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: Text(item.hasResume ? '继续播放' : '播放',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700))),
                              if (episode && item.seriesId != null)
                                OutlinedButton.icon(
                                    onPressed: () async {
                                      try {
                                        final series = await widget.api
                                            .fetchDetail(item.seriesId!);
                                        if (mounted) {
                                          await Navigator.of(context).push(
                                              MaterialPageRoute(
                                                  builder: (_) => DetailPage(
                                                      api: widget.api,
                                                      item: series,
                                                      actions:
                                                          widget.actions)));
                                        }
                                      } catch (_) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content: Text('暂时无法加载剧集列表')));
                                        }
                                      }
                                    },
                                    icon: const Icon(
                                        Icons.video_library_outlined),
                                    label: const Text('查看全部剧集')),
                            ]),
                      ])),
                ])),
          ])),
      Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 6, 32, 32),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (progress != null) ...[
                          Row(children: [
                            const Icon(Icons.history_rounded,
                                color: _accent, size: 18),
                            const SizedBox(width: 8),
                            Text(
                                '已观看 ${position.inHours > 0 ? '${position.inHours} 小时 ' : ''}${position.inMinutes.remainder(60)} 分钟',
                                style: const TextStyle(color: _muted)),
                            const Spacer(),
                            Text('${(progress * 100).round()}%',
                                style: const TextStyle(color: _muted))
                          ]),
                          const SizedBox(height: 10),
                          LinearProgressIndicator(
                              value: progress,
                              minHeight: 4,
                              borderRadius: BorderRadius.circular(4)),
                          const SizedBox(height: 24),
                        ] else if (item.played)
                          const Padding(
                              padding: EdgeInsets.only(bottom: 18),
                              child: Text('已观看',
                                  style: TextStyle(color: _accent))),
                        if (item.genres.isNotEmpty)
                          Wrap(spacing: 8, runSpacing: 6, children: [
                            for (final genre in item.genres)
                              Chip(
                                  label: Text(genre),
                                  side: const BorderSide(color: _line),
                                  backgroundColor: _panel)
                          ]),
                        const SizedBox(height: 20),
                        const Text('剧情简介',
                            style: TextStyle(
                                fontSize: 19, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 12),
                        Text(
                            item.overview?.trim().isNotEmpty == true
                                ? item.overview!
                                : '暂无剧情介绍',
                            style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 14,
                                height: 1.75)),
                        if (offline)
                          const Padding(
                              padding: EdgeInsets.only(top: 18),
                              child: Text('详细信息暂不可用',
                                  style: TextStyle(color: _muted))),
                      ])))),
    ]));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.item.name),
          backgroundColor: _bg,
          actions: [
            if (widget.item.playable)
              TextButton.icon(
                label: const Text('媒体信息'),
                icon: const Icon(Icons.info_outline),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => DesktopMediaInfoDialog(
                    api: widget.api, item: widget.item),
                ),
              ),
            const SizedBox(width: 12),
          ],
        ),
        body: FutureBuilder<JellyfinItem>(
            future: detail,
            builder: (context, snapshot) {
              // An unavailable details endpoint must not prevent opening the item.
              final item = snapshot.data ?? widget.item;
              if (item.type == 'Series' || item.type == 'Season') {
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                          padding: const EdgeInsets.fromLTRB(28, 20, 28, 12),
                          child: Row(children: [
                            ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                    width: 76,
                                    height: 108,
                                    child: Image.network(
                                        widget.api.imageUrl(item.id).toString(),
                                        headers: widget.api.mediaHeaders,
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stack) =>
                                            const ColoredBox(
                                                color: _panel,
                                                child: Icon(Icons.tv))))),
                            const SizedBox(width: 18),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text(item.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall),
                                  const SizedBox(height: 8),
                                  Text(item.overview ?? item.subtitle,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: _muted)),
                                ])),
                          ])),
                      Expanded(
                          child: EpisodeBrowser(
                              api: widget.api,
                              load: () => item.type == 'Series'
                                  ? widget.api.fetchSeriesEpisodes(item.id)
                                  : widget.api.children(item),
                              onSelect: (episode) => Navigator.of(context).push(
                                  VideoPlaybackRoute(
                                      builder: (_) => widget.actions
                                          .videoPage(widget.api, episode))))),
                    ]);
              }
              if (item.playable && !item.isAudio) {
                return _mediaDetail(item, snapshot.hasError);
              }
              return SingleChildScrollView(
                  child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1000),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                  width: 225,
                                  child: AspectRatio(
                                      aspectRatio: 2 / 3,
                                      child: Image.network(
                                          widget.api
                                              .imageUrl(item.id)
                                              .toString(),
                                          headers: widget.api.mediaHeaders,
                                          fit: BoxFit.cover,
                                          errorBuilder:
                                              (context, error, stackTrace) =>
                                                  const ColoredBox(
                                                      color: _panel,
                                                      child: Icon(Icons.movie,
                                                          size: 72))))),
                              const SizedBox(width: 30),
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    Text(item.name,
                                        style: Theme.of(context)
                                            .textTheme
                                            .headlineMedium),
                                    const SizedBox(height: 10),
                                    Text(item.subtitle,
                                        style: const TextStyle(
                                            color: Colors.white60)),
                                    if (item.genres.isNotEmpty)
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(top: 10),
                                          child: Text(item.genres.join(' · '))),
                                    const SizedBox(height: 18),
                                    Text(item.overview?.isNotEmpty == true
                                        ? item.overview!
                                        : '暂无剧情介绍'),
                                    const SizedBox(height: 24),
                                    if (item.playable)
                                      FilledButton.icon(
                                          onPressed: () {
                                            if (item.isAudio) {
                                              widget.actions.playMusic(
                                                  widget.api, item, [item]);
                                            } else {
                                              Navigator.of(context).push(
                                                  VideoPlaybackRoute<void>(
                                                      builder: (_) => widget
                                                          .actions
                                                          .videoPage(widget.api,
                                                              item)));
                                            }
                                          },
                                          icon: const Icon(Icons.play_arrow),
                                          label: Text(item.hasResume
                                              ? '继续播放'
                                              : '立即播放')),
                                    if (!item.playable)
                                      FilledButton.icon(
                                          onPressed: () => Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                  builder: (_) =>
                                                      _CollectionPage(
                                                          api: widget.api,
                                                          item: item,
                                                          actions:
                                                              widget.actions))),
                                          icon: const Icon(Icons.view_list),
                                          label: Text(item.type == 'MusicAlbum'
                                              ? '查看曲目'
                                              : '浏览内容')),
                                    if (snapshot.hasError)
                                      const Padding(
                                          padding: EdgeInsets.only(top: 12),
                                          child: Text('详细元数据暂不可用，显示媒体库中的资料',
                                              style: TextStyle(
                                                  color: Colors.amber))),
                                  ])),
                            ],
                          ))));
            }),
      );
}

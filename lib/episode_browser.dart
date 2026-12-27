// Keep Material API consistent with the rest of the current Flutter app.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'jellyfin_api.dart';

/// Shared by the series detail page and the in-player episode picker.
class EpisodeBrowser extends StatefulWidget {
  final JellyfinApi api;
  final Future<List<JellyfinItem>> Function() load;
  final JellyfinItem? current;
  final String currentLabel;
  final ValueChanged<JellyfinItem> onSelect;
  const EpisodeBrowser({super.key, required this.api, required this.load,
    this.current, this.currentLabel = '正在播放', required this.onSelect});

  @override
  State<EpisodeBrowser> createState() => _EpisodeBrowserState();
}

class _EpisodeBrowserState extends State<EpisodeBrowser> {
  static const _episodeExtent = 96.0;
  late Future<List<JellyfinItem>> future = widget.load();
  int? selectedSeason;
  bool seasonChosen = false;
  bool positionedCurrent = false;
  final scroll = ScrollController();
  final _currentSeasonChip = GlobalKey();

  @override
  void dispose() { scroll.dispose(); super.dispose(); }

  String _seasonName(int? number) => number == null ? '其他剧集' :
      number == 0 ? '特别篇' : '第 $number 季';

  String _progress(JellyfinItem item) {
    if (item.played && !item.hasResume) return '已观看';
    if (item.hasResume) {
      final time = item.resumeAt;
      return '看到 ${time.inHours > 0 ? '${time.inHours} 小时 ' : ''}${time.inMinutes.remainder(60)} 分钟';
    }
    return item.runTimeTicks == null ? '' : '${(item.runTimeTicks! / 600000000).round()} 分钟';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<JellyfinItem>>(
    future: future, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('剧集加载失败'),
          TextButton.icon(onPressed: () {
            final retry = widget.load();
            setState(() { future = retry; });
          },
            icon: const Icon(Icons.refresh), label: const Text('重新加载')),
        ]));
      }
      final episodes = sortEpisodes(snapshot.data ?? []);
      if (episodes.isEmpty) return const Center(child: Text('暂无可播放剧集'));
      final groups = <int?, List<JellyfinItem>>{};
      JellyfinItem? listedCurrent;
      for (final episode in episodes) {
        groups.putIfAbsent(episode.parentIndexNumber, () => []).add(episode);
        if (episode.id == widget.current?.id) listedCurrent = episode;
      }
      final currentSeason =
          (listedCurrent ?? widget.current)?.parentIndexNumber;
      final season = seasonChosen && groups.containsKey(selectedSeason) ? selectedSeason :
        widget.current != null && groups.containsKey(currentSeason)
          ? currentSeason :
          groups.keys.firstWhere((key) => key != null && key > 0, orElse: () => groups.keys.first);
      final items = groups[season]!;
      final colors = Theme.of(context).colorScheme;
      if (!positionedCurrent && !seasonChosen && listedCurrent != null) {
        positionedCurrent = true;
        final index = items.indexOf(listedCurrent);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || seasonChosen || !scroll.hasClients) return;
          final position = scroll.position;
          final offset = index * _episodeExtent -
              (position.viewportDimension - _episodeExtent) / 2;
          scroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
          if (_currentSeasonChip.currentContext case final chip?) {
            Scrollable.ensureVisible(chip, alignment: .5);
          }
        });
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final entry in groups.entries)
                Padding(padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: listedCurrent != null && entry.key == currentSeason
                        ? _currentSeasonChip
                        : null,
                    label: Text(_seasonName(entry.key)), selected: entry.key == season,
                    onSelected: (_) => setState(() {
                      selectedSeason = entry.key;
                      seasonChosen = true;
                      if (scroll.hasClients) scroll.jumpTo(0);
                    }))),
            ]))),
        Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
          child: Text('${items.length} 集', style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12))),
        Expanded(child: ListView.builder(
          key: ValueKey(season), controller: scroll, itemExtent: _episodeExtent,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          itemCount: items.length, itemBuilder: (context, index) {
            final item = items[index];
            final current = item.id == widget.current?.id;
            final total = item.runTimeTicks ?? 0;
            final progress = total > 0 && item.hasResume ?
              (item.playbackPositionTicks / total).clamp(0.0, 1.0).toDouble() : null;
            return Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: current ? colors.primary.withValues(alpha: .12) : colors.surface,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10), onTap: () => widget.onSelect(item),
                  child: Padding(padding: const EdgeInsets.all(10), child: Row(children: [
                    ClipRRect(borderRadius: BorderRadius.circular(6),
                      child: SizedBox(width: 120, height: 68, child: Stack(fit: StackFit.expand, children: [
                        Image.network(widget.api.imageUrl(item.id, width: 360).toString(),
                          headers: widget.api.mediaHeaders, fit: BoxFit.cover,
                          errorBuilder: (context, error, stack) => const ColoredBox(
                            color: Color(0xFF252730), child: Icon(Icons.movie_outlined))),
                        if (progress != null) Positioned(bottom: 0, left: 0, right: 0,
                          child: LinearProgressIndicator(value: progress, minHeight: 3)),
                      ]))),
                    const SizedBox(width: 14),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${item.indexNumber == null ? '' : '第 ${item.indexNumber} 集  ·  '}${item.name}',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600, color: current ? colors.primary : null)),
                      const SizedBox(height: 5),
                      Text(current ? widget.currentLabel : _progress(item),
                        style: TextStyle(color: current ? colors.primary : colors.onSurfaceVariant, fontSize: 12)),
                      if (item.overview?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 5),
                        child: Text(item.overview!, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12))),
                    ])),
                    const SizedBox(width: 8),
                    Icon(current ? Icons.equalizer_rounded : item.played && !item.hasResume ?
                      Icons.check_circle_outline_rounded : Icons.play_arrow_rounded,
                      size: 22, color: current ? colors.primary : colors.onSurfaceVariant),
                  ])),
                ),
              ),
            );
          })),
      ]);
    });
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_home.dart';
import 'mobile_media_info.dart';

class MobileMediaDetails extends StatefulWidget {
  const MobileMediaDetails({
    super.key,
    required this.api,
    required this.item,
    required this.play,
    this.trial,
    this.currentEpisodeId,
    this.initialEpisodes,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final ValueChanged<JellyfinItem> play;
  final ValueChanged<JellyfinItem>? trial;
  final String? currentEpisodeId;
  final AsyncSnapshot<List<JellyfinItem>>? initialEpisodes;

  @override
  State<MobileMediaDetails> createState() => _MobileMediaDetailsState();
}

class _MobileMediaDetailsState extends State<MobileMediaDetails> {
  static const _episodeLoadingDelay = Duration(milliseconds: 300);
  static const _minimumEpisodeLoading = Duration(milliseconds: 160);
  late Future<List<JellyfinItem>>? _episodes =
      widget.initialEpisodes == null ? _loadEpisodes() : null;
  Timer? _episodeLoadingTimer, _episodeLoadingHoldTimer;
  Completer<void>? _episodeLoadingHold;
  final _showEpisodeLoading = ValueNotifier(false);
  int _seasonIndex = 0;

  Future<List<JellyfinItem>> _loadEpisodes() async {
    _cancelEpisodeLoading();
    _episodeLoadingHold = null;
    _showEpisodeLoading.value = false;
    final timer = _episodeLoadingTimer = Timer(
      _episodeLoadingDelay,
      () {
        final hold = _episodeLoadingHold = Completer<void>();
        _episodeLoadingHoldTimer = Timer(_minimumEpisodeLoading, hold.complete);
        _showEpisodeLoading.value = true;
      },
    );
    try {
      return await widget.api.fetchSeriesEpisodes(widget.item.id);
    } finally {
      timer.cancel();
      // Don't let a reply just after the threshold flash the bar for one frame.
      if (_episodeLoadingHold case final hold?) await hold.future;
    }
  }

  void _cancelEpisodeLoading() {
    _episodeLoadingTimer?.cancel();
    _episodeLoadingHoldTimer?.cancel();
    if (_episodeLoadingHold case final hold? when !hold.isCompleted) {
      hold.complete();
    }
  }

  @override
  void dispose() {
    _cancelEpisodeLoading();
    _showEpisodeLoading.dispose();
    super.dispose();
  }

  Future<void> _openSpecifications(JellyfinItem item) async {
    var request = widget.api.fetchMediaSpecifications(item);
    var selected = 0;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .84,
        child: SafeArea(
          top: false,
          child: StatefulBuilder(builder: (context, refresh) {
            return FutureBuilder<List<PlaybackPlan>>(
              future: request,
              builder: (context, snapshot) {
                final plans = snapshot.data ?? const <PlaybackPlan>[];
                return Column(children: [
                  Text('媒体规格', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  if (snapshot.connectionState != ConnectionState.done)
                    const Expanded(
                        child: Center(child: CircularProgressIndicator()))
                  else if (snapshot.hasError)
                    Expanded(
                        child: Center(
                            child: TextButton(
                      onPressed: () => refresh(() {
                        selected = 0;
                        request = widget.api.fetchMediaSpecifications(item);
                      }),
                      child: const Text('媒体规格读取失败，点此重试'),
                    )))
                  else if (plans.isEmpty)
                    const Expanded(child: Center(child: Text('服务器未报告媒体规格')))
                  else ...[
                    if (plans.length > 1)
                      DropdownButton<int>(
                        value: selected,
                        onChanged: (index) {
                          if (index != null) refresh(() => selected = index);
                        },
                        items: [
                          for (var i = 0; i < plans.length; i++)
                            DropdownMenuItem(
                                value: i, child: Text('版本 ${i + 1}')),
                        ],
                      ),
                    Expanded(
                        child: MobileMediaInfoPanel(
                      key: ValueKey(selected),
                      plan: plans[selected],
                      heading: '原始片源 · Jellyfin 元数据',
                    )),
                  ],
                ]);
              },
            );
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, bounds) {
          final palette = CinemaGlassPalette.of(context);
          final margin = bounds.maxWidth >= 620 ? 28.0 : 16.0;
          final gutter = math.max(margin, (bounds.maxWidth - 1060) / 2);
          // A keyboard or window inset may change height during navigation;
          // keep the header anchored at the same inset for this width.
          final topInset = bounds.maxWidth >= 350 ? margin + 16 : margin;
          final contentWidth = math.max(0.0, bounds.maxWidth - gutter * 2);
          final heroHeight = math.min(
            bounds.maxHeight,
            (bounds.maxWidth * .60).clamp(320.0, 620.0),
          );
          return ColoredBox(
            color: palette.canvas,
            child: Stack(children: [
              if (heroHeight > 0 && !MediaQuery.highContrastOf(context))
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: heroHeight,
                  child: IgnorePointer(
                    child: Stack(fit: StackFit.expand, children: [
                      CinemaMediaBackdrop(
                        key: ValueKey(
                            'mobile-detail-backdrop-${widget.item.id}'),
                        api: widget.api,
                        item: widget.item,
                        width: bounds.maxWidth >= 620 ? 1280 : 720,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              palette.canvas.withValues(
                                  alpha: palette.isDark ? .36 : .52),
                              palette.canvas.withValues(
                                  alpha: palette.isDark ? .72 : .85),
                              palette.canvas,
                            ],
                            stops: const [0, .60, 1],
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              Material(
                type: MaterialType.transparency,
                child: CustomScrollView(
                  primary: false,
                  slivers: [
                    SliverPadding(
                      padding:
                          EdgeInsets.fromLTRB(gutter, topInset, gutter, 16),
                      sliver: SliverToBoxAdapter(
                        child: _header(widget.item, width: contentWidth),
                      ),
                    ),
                    if (widget.item.type == 'Series')
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, margin),
                        sliver: _episodeList(),
                      ),
                    if (widget.item.type != 'Series')
                      SliverToBoxAdapter(child: SizedBox(height: margin)),
                  ],
                ),
              ),
            ]),
          );
        },
      );

  Widget _header(JellyfinItem item, {required double width}) {
    final roomy = width >= 564;
    final compactRow = width >= 260;
    final overview = item.overview?.trim() ?? '';
    final genres = item.genres
        .map((genre) => genre.trim())
        .where((genre) => genre.isNotEmpty)
        .toSet();
    final synopsis = overview.isEmpty && genres.isEmpty
        ? null
        : _synopsis(overview, genres, roomy: roomy);
    final artwork = ClipRRect(
      key: const ValueKey('mobile-detail-cover'),
      borderRadius: BorderRadius.circular(roomy ? 20 : 13),
      child: AspectRatio(
        aspectRatio: compactRow ? 2 / 3 : 16 / 9,
        child: ColoredBox(
          color: CinemaGlassPalette.of(context).selection,
          child: CinemaArtwork(
            api: widget.api,
            item: item,
            wide: !compactRow,
            preferPoster: compactRow,
            easeIn: true,
            width: roomy ? 620 : 360,
          ),
        ),
      ),
    );
    final identity = _identity(item, roomy: roomy);
    final controls = _controls(item);
    if (roomy) {
      return Row(
        key: const ValueKey('mobile-tablet-detail-header'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: (width * .29).clamp(164.0, 256.0), child: artwork),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _detailCard(
                  roomy: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [identity, ...controls],
                  ),
                ),
                if (synopsis != null) ...[const SizedBox(height: 12), synopsis],
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _detailCard(
          roomy: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compactRow)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: (width * .28).clamp(76.0, 114.0),
                      child: artwork,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: identity),
                  ],
                )
              else ...[
                artwork,
                const SizedBox(height: 12),
                identity,
              ],
              ...controls,
            ],
          ),
        ),
        if (synopsis != null) ...[const SizedBox(height: 10), synopsis],
      ],
    );
  }

  Widget _detailCard({required bool roomy, required Widget child}) {
    return CinemaGlassPane(
      radius: roomy ? 22 : 17,
      // Keep the card color stable as the artwork behind it resolves.
      opacity: 1,
      shadow: false,
      child: Padding(
        padding: EdgeInsets.all(roomy ? 20 : 12),
        child: child,
      ),
    );
  }

  Widget _identity(JellyfinItem item, {required bool roomy}) {
    final palette = CinemaGlassPalette.of(context);
    final text = Theme.of(context).textTheme;
    final ticks = item.runTimeTicks ?? 0;
    final rating = item.communityRating;
    final facts = [
      if (item.year case final year? when year > 0)
        (Icons.calendar_today_outlined, '$year'),
      if (ticks > 0)
        (
          Icons.schedule_rounded,
          '${math.max(1, (ticks / 600000000).round())} 分钟'
        ),
      if (rating != null && rating.isFinite && rating > 0)
        (Icons.star_outline_rounded, rating.toStringAsFixed(1)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          switch (item.type) {
            'Movie' => '电影',
            'Series' => '电视剧',
            _ => item.subtitle,
          },
          style: text.labelLarge?.copyWith(
            color: palette.accent,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          item.name,
          style: (roomy ? text.headlineMedium : text.titleLarge)
              ?.copyWith(fontWeight: FontWeight.w800, height: 1.15),
        ),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: roomy ? 13 : 9,
            runSpacing: 4,
            children: [
              for (final (icon, label) in facts)
                Text.rich(
                  TextSpan(children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Icon(icon, size: 15, color: palette.muted),
                    ),
                    TextSpan(text: ' $label'),
                  ]),
                  style: text.bodySmall?.copyWith(color: palette.muted),
                ),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _controls(JellyfinItem item) {
    final palette = CinemaGlassPalette.of(context);
    final text = Theme.of(context).textTheme;
    final ticks = item.runTimeTicks ?? 0;
    final progress = item.hasResume && ticks > 0
        ? (item.playbackPositionTicks / ticks).clamp(0.0, 1.0)
        : null;
    return [
      if (item.playable) ...[
        const SizedBox(height: 12),
        _actions(item),
      ],
      if (progress != null) ...[
        const SizedBox(height: 10),
        Text(
          '已观看 ${(progress * 100).round()}%',
          style: text.labelMedium?.copyWith(color: palette.muted),
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: progress,
          minHeight: 4,
          borderRadius: BorderRadius.circular(4),
        ),
      ] else if (item.played) ...[
        const SizedBox(height: 8),
        Text('已观看', style: text.labelMedium?.copyWith(color: palette.muted)),
      ],
    ];
  }

  Widget _synopsis(String overview, Set<String> genres, {required bool roomy}) {
    final palette = CinemaGlassPalette.of(context);
    final text = Theme.of(context).textTheme;
    return _detailCard(
      roomy: roomy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (genres.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final genre in genres)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.selection,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      child: Text(genre, style: text.labelMedium),
                    ),
                  ),
              ],
            ),
          if (overview.isNotEmpty) ...[
            if (genres.isNotEmpty) const SizedBox(height: 10),
            Text('剧情简介',
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              overview,
              style:
                  text.bodyMedium?.copyWith(color: palette.muted, height: 1.55),
            ),
          ],
        ],
      ),
    );
  }

  Widget _actions(JellyfinItem item) => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FilledButton.icon(
            onPressed: () => widget.play(item),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(item.hasResume ? '继续播放' : '播放'),
          ),
          if (!item.isAudio)
            OutlinedButton.icon(
              onPressed: () => _openSpecifications(item),
              icon: const Icon(Icons.info_outline_rounded),
              label: const Text('媒体规格'),
            ),
          if (widget.trial case final trial?)
            OutlinedButton(
              onPressed: () => trial(item),
              child: const Text('HDR10 试播'),
            ),
        ],
      );

  Widget _episodeHeading(BuildContext context) =>
      Text('剧集', style: Theme.of(context).textTheme.titleLarge);

  Widget _episodeList() => FutureBuilder<List<JellyfinItem>>(
        future: _episodes,
        builder: (context, loading) {
          final snapshot = _episodes == null ? widget.initialEpisodes! : loading;
          if (snapshot.connectionState != ConnectionState.done) {
            // For fast responses the heading, season tabs, and rows appear
            // together, without painting an incomplete section first.
            return ValueListenableBuilder<bool>(
              valueListenable: _showEpisodeLoading,
              builder: (context, show, _) => SliverToBoxAdapter(
                child: show
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _episodeHeading(context),
                          const SizedBox(height: 10),
                          const LinearProgressIndicator(minHeight: 2),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            );
          }
          final palette = CinemaGlassPalette.of(context);
          final seasons = <int?, List<JellyfinItem>>{};
          for (final episode in snapshot.data ?? const <JellyfinItem>[]) {
            (seasons[episode.parentIndexNumber] ??= []).add(episode);
          }
          final entries = seasons.entries.toList();
          final currentId = widget.currentEpisodeId;
          final index = math.min(_seasonIndex, math.max(0, entries.length - 1));
          final episodes =
              entries.isEmpty ? const <JellyfinItem>[] : entries[index].value;
          String seasonLabel(int? number) => switch (number) {
                null => '其他剧集',
                0 => '特别篇',
                _ => '第 $number 季',
              };
          Widget episodeTile(BuildContext context, int index) {
            final episode = episodes[index];
            final current = episode.id == currentId;
            final status = [
              if (episode.indexNumber case final n?) '第 $n 集',
              if (current) '当前集',
              if (episode.hasResume) '继续观看' else if (episode.played) '已观看',
            ].join(' · ');
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                key: ValueKey('mobile-detail-episode-${episode.id}'),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                selected: current,
                selectedTileColor: palette.accent.withValues(alpha: .12),
                tileColor: palette.selection,
                leading: Icon(
                  Icons.play_circle_outline_rounded,
                  color: palette.accent,
                ),
                title: Text(episode.name,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: status.isEmpty ? null : Text(status),
                onTap: () => widget.play(episode),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: '媒体规格',
                    onPressed: () => _openSpecifications(episode),
                    icon: const Icon(Icons.info_outline_rounded),
                  ),
                  if (widget.trial != null)
                    PopupMenuButton<String>(
                      tooltip: '剧集播放选项',
                      onSelected: (_) => widget.trial?.call(episode),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'hdr10', child: Text('HDR10 试播')),
                      ],
                    ),
                ]),
              ),
            );
          }

          return SliverMainAxisGroup(slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _episodeHeading(context),
                      if (seasons.length > 1)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [
                            for (final (i, entry) in entries.indexed)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(seasonLabel(entry.key)),
                                  selected: index == i,
                                  onSelected: (_) =>
                                      setState(() => _seasonIndex = i),
                                ),
                              ),
                          ]),
                        ),
                    ]),
              ),
            ),
            if (snapshot.hasError)
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text(switch (snapshot.error) {
                    JellyfinApiException(:final message) => message,
                    TimeoutException() => '剧集加载超时，请重试。',
                    _ => '暂时无法读取剧集',
                  }),
                  trailing: TextButton(
                    onPressed: () {
                      final request = _loadEpisodes();
                      setState(() {
                        _episodes = request;
                      });
                    },
                    child: const Text('重试'),
                  ),
                ),
              )
            else if (episodes.isEmpty)
              const SliverToBoxAdapter(child: Text('没有可见的剧集。'))
            else
              SliverList.builder(
                itemCount: episodes.length,
                itemBuilder: episodeTile,
              ),
          ]);
        },
      );
}

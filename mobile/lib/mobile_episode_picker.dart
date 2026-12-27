import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_player_panel.dart';

Future<JellyfinItem?> showMobileEpisodes(
  BuildContext context, {
  required Future<List<JellyfinItem>> episodes,
  required String activeId,
  MobilePlayerAnchor? anchor,
  bool Function()? current,
}) async {
  final origin = ModalRoute.of(context);
  // A ready result can use the natural panel height, including short seasons.
  // If the server is slow, reserve the space before showing the loading state.
  final response = episodes.then<List<JellyfinItem>?>(
    sortEpisodes,
    onError: (Object _, StackTrace __) => null,
  );
  var ready = true;
  final initial = await response.timeout(
    const Duration(milliseconds: 160),
    onTimeout: () {
      ready = false;
      return null;
    },
  );
  if (!context.mounted ||
      origin?.isCurrent == false ||
      current?.call() == false) {
    return null;
  }
  Widget contents(BuildContext sheet, List<JellyfinItem>? items) {
    if (items == null) {
      return const ListTile(dense: true, title: Text('未能读取剧集，请稍后重试'));
    }
    if (items.isEmpty) {
      return const ListTile(dense: true, title: Text('此剧没有可选剧集'));
    }
    return _SeasonPicker(
      items: items,
      activeId: activeId,
      onSelect: (item) => Navigator.pop(sheet, item),
    );
  }

  return showMobilePlayerPanel<JellyfinItem>(
    context,
    title: '选择剧集',
    anchor: anchor,
    icon: Icons.playlist_play_rounded,
    heightFactor: .66,
    sideWidth: 280,
    phoneWidth: 320,
    maxHeight: 308,
    builder: (sheet) => ready
        ? contents(sheet, initial)
        : LayoutBuilder(
            builder: (_, bounds) => SizedBox(
              height: bounds.maxHeight,
              child: FutureBuilder<List<JellyfinItem>?>(
                future: response,
                builder: (_, snapshot) =>
                    snapshot.connectionState == ConnectionState.done
                        ? contents(sheet, snapshot.data)
                        : const Align(
                            alignment: Alignment.topCenter,
                            child: Padding(
                              padding: EdgeInsets.all(18),
                              child: LinearProgressIndicator(minHeight: 2),
                            ),
                          ),
              ),
            ),
          ),
  );
}

/// Measure and position the scrollable without painting its offset-zero frame.
Widget _positionedContent(bool ready, Widget child) => Visibility(
      visible: ready,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: child,
    );

class _SeasonPicker extends StatefulWidget {
  const _SeasonPicker({
    required this.items,
    required this.activeId,
    required this.onSelect,
  });

  final List<JellyfinItem> items;
  final String activeId;
  final ValueChanged<JellyfinItem> onSelect;

  @override
  State<_SeasonPicker> createState() => _SeasonPickerState();
}

class _SeasonPickerState extends State<_SeasonPicker> {
  final _seasons = <int?, List<JellyfinItem>>{};
  final _initialChip = GlobalKey();
  late final int? _initialSeason;
  late int? _season;
  bool _seasonPositioned = false;

  @override
  void initState() {
    super.initState();
    JellyfinItem? active;
    for (final item in widget.items) {
      (_seasons[item.parentIndexNumber] ??= []).add(item);
      if (item.id == widget.activeId) active = item;
    }
    _season = _initialSeason = active != null
        ? active.parentIndexNumber
        : _seasons.keys.firstWhere((season) => season != null && season > 0,
            orElse: () => _seasons.keys.first);
    if (_seasons.length > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_initialChip.currentContext case final chip?) {
          Scrollable.ensureVisible(chip, alignment: .5);
        }
        setState(() => _seasonPositioned = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_seasons.length > 1)
            _positionedContent(
              _seasonPositioned,
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Row(children: [
                  for (final season in _seasons.keys)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        key: season == _initialSeason ? _initialChip : null,
                        labelStyle: Theme.of(context).textTheme.labelMedium,
                        visualDensity: VisualDensity.compact,
                        label: Text(switch (season) {
                          null => '其他剧集',
                          0 => '特别篇',
                          _ => '第 $season 季',
                        }),
                        selected: season == _season,
                        onSelected: (selected) {
                          if (selected) setState(() => _season = season);
                        },
                      ),
                    ),
                ]),
              ),
            ),
          Flexible(
            child: _EpisodeList(
              key: ValueKey(_season),
              items: _seasons[_season]!,
              activeId: widget.activeId,
              onSelect: widget.onSelect,
            ),
          ),
        ],
      );
}

class _EpisodeList extends StatefulWidget {
  const _EpisodeList({
    super.key,
    required this.items,
    required this.activeId,
    required this.onSelect,
  });

  final List<JellyfinItem> items;
  final String activeId;
  final ValueChanged<JellyfinItem> onSelect;

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _prototype = GlobalKey();
  bool _positioned = false;

  @override
  void initState() {
    super.initState();
    final index = widget.items.indexWhere((item) => item.id == widget.activeId);
    if (index <= 0) {
      _positioned = true;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final extent = _prototype.currentContext?.size?.height;
      if (_scroll.hasClients && extent != null) {
        final position = _scroll.position;
        final offset =
            index * extent - (position.viewportDimension - extent) / 2;
        _scroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
      }
      setState(() => _positioned = true);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final titleStyle = Theme.of(context).textTheme.bodyMedium;
    final badgeStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onPrimary,
        fontWeight: FontWeight.w700);
    final selectedColor = Color.alphaBlend(
        palette.accent.withValues(alpha: palette.isDark ? .23 : .15),
        palette.surface);
    const shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)));
    return _positionedContent(
        _positioned,
        ListView.builder(
          controller: _scroll,
          primary: false,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          // Measure a single-line row at the user's text scale. The fixed
          // extent lets the list jump to a distant episode without building it.
          prototypeItem: ListTile(
            key: _prototype,
            dense: true,
            visualDensity: VisualDensity.compact,
            minTileHeight: 44,
            title: Text('剧集', style: titleStyle, maxLines: 1),
            trailing: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text('当前播放', style: badgeStyle, maxLines: 1),
            ),
          ),
          itemCount: widget.items.length,
          itemBuilder: (_, i) {
            final item = widget.items[i];
            final active = item.id == widget.activeId;
            final number = item.indexNumber;
            return ListTile(
              key: ValueKey('choose-episode-${item.id}'),
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsets.symmetric(horizontal: 9),
              minTileHeight: 44,
              horizontalTitleGap: 7,
              minLeadingWidth: 26,
              selected: active,
              shape: active
                  ? shape.copyWith(side: BorderSide(color: palette.accent))
                  : shape,
              selectedTileColor: selectedColor,
              selectedColor: palette.accent,
              leading: number == null
                  ? Icon(active ? Icons.play_arrow_rounded : Icons.tv_outlined,
                      size: 17)
                  : Text('$number',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: active ? palette.accent : palette.muted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
              title: Text(item.name,
                  style: titleStyle?.copyWith(
                      fontWeight: active ? FontWeight.w700 : null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              trailing: active
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 3),
                        child: Text('当前播放', style: badgeStyle, maxLines: 1),
                      ),
                    )
                  : null,
              onTap: active ? null : () => widget.onSelect(item),
            );
          },
        ));
  }
}

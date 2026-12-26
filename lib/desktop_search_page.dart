import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_appearance.dart';
import 'cinema_glass.dart';
import 'jellyfin_api.dart';
import 'music_library_view.dart';

Map<ShortcutActivator, VoidCallback> desktopSearchShortcuts(
        VoidCallback open) =>
    {
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): open,
      const SingleActivator(LogicalKeyboardKey.keyF, meta: true): open,
    };

class DesktopSearchPage extends StatefulWidget {
  const DesktopSearchPage({
    super.key,
    required this.api,
    required this.onOpen,
    required this.onPlay,
    this.library,
    this.embedded = false,
    this.inputFocus,
  });

  final JellyfinApi api;
  final JellyfinLibrary? library;
  final bool embedded;
  final FocusNode? inputFocus;
  final ValueChanged<JellyfinItem> onOpen;
  final PlayMusic onPlay;

  @override
  State<DesktopSearchPage> createState() => _DesktopSearchPageState();
}

class _DesktopSearchPageState extends State<DesktopSearchPage> {
  static const _pageSize = 48;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _results = <JellyfinItem>[];
  final _seen = <String>{};
  Timer? _debounce;
  var _version = 0;
  var _offset = 0;
  var _term = '';
  var _searching = false;
  var _loadingMore = false;
  var _hasMore = false;
  int? _total;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _change(String value) {
    final term = value.trim();
    if (term == _term) return;
    _debounce?.cancel();
    final version = ++_version;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _term = term;
      _results.clear();
      _seen.clear();
      _offset = 0;
      _total = null;
      _error = null;
      _searching = term.isNotEmpty;
      _loadingMore = false;
      _hasMore = false;
    });
    if (term.isNotEmpty) {
      _debounce = Timer(const Duration(milliseconds: 350), () {
        unawaited(_fetch(version, first: true));
      });
    }
  }

  Future<void> _fetch(int version, {required bool first}) async {
    if (!mounted ||
        version != _version ||
        _term.isEmpty ||
        widget.api.token == null ||
        (!first && (_searching || _loadingMore))) {
      return;
    }
    setState(() {
      _error = null;
      _searching = first;
      _loadingMore = !first;
    });
    final offset = _offset;
    try {
      final page = await widget.api.searchItems(
        _term,
        startIndex: offset,
        limit: _pageSize,
        types: widget.library?.searchTypes ?? JellyfinLibrary.allSearchTypes,
        parentId: widget.library?.id,
        includeFileName: true,
      );
      if (!mounted || version != _version) return;
      setState(() {
        final received = page.receivedCount ?? page.items.length;
        _offset = offset + received;
        _results.addAll(page.items.where((item) => _seen.add(item.id)));
        _total = page.total ?? _total;
        _hasMore = received > 0 &&
            (_total == null ? received >= _pageSize : _offset < _total!);
        _searching = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || version != _version) return;
      setState(() {
        _error = '服务器搜索失败：$e';
        _searching = false;
        _loadingMore = false;
      });
    }
  }

  void _open(JellyfinItem item) {
    if (item.isAudio) {
      widget.onPlay(item, _results.where((result) => result.isAudio).toList());
    } else {
      widget.onOpen(item);
    }
  }

  @override
  Widget build(BuildContext context) => CinemaThemed(
        child: Builder(
            builder: (context) => Scaffold(
                  appBar: cinemaPageBar(
                    context,
                    widget.library == null
                        ? '搜索'
                        : '搜索 · ${widget.library!.name}',
                    embedded: widget.embedded,
                    compact: true,
                  ),
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(28, 12, 28, 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 680),
                            child: TextField(
                              controller: _input,
                              autofocus: !widget.embedded,
                              focusNode: widget.inputFocus,
                              onChanged: _change,
                              decoration: cinemaSearchPill(context, hint: '搜索'),
                            ),
                          ),
                        ),
                      ),
                      if (_searching)
                        const LinearProgressIndicator(minHeight: 2),
                      Expanded(
                        child: CustomScrollView(
                          controller: _scroll,
                          slivers: [
                            if (_term.isEmpty)
                              const SliverFillRemaining(
                                hasScrollBody: false,
                                child: SafeArea(
                                  top: false,
                                  child: CinemaSearchPrompt('输入关键词搜索媒体'),
                                ),
                              )
                            else ...[
                              if (_error case final error?)
                                _block(ListTile(
                                  title: Text(error,
                                      style: TextStyle(
                                          color: CinemaGlassPalette.of(context)
                                              .warning)),
                                  trailing: TextButton(
                                    onPressed: () =>
                                        _fetch(_version, first: _offset == 0),
                                    child: const Text('重试'),
                                  ),
                                )),
                              if (_results.isEmpty &&
                                  !_searching &&
                                  _error == null)
                                _block(
                                    const Center(child: Text('服务器上没有匹配的媒体'))),
                              if (_results.isNotEmpty) ...[
                                _block(Text(
                                  '匹配媒体 · ${_results.length} 项',
                                  style: Theme.of(context).textTheme.titleLarge,
                                )),
                                SliverPadding(
                                  padding:
                                      const EdgeInsets.fromLTRB(28, 0, 28, 16),
                                  sliver: widget.library?.isMusic == true
                                      ? SliverList.builder(
                                          itemCount: _results.length,
                                          itemBuilder: (_, index) {
                                            final item = _results[index];
                                            return MusicTrackRow(
                                              api: widget.api,
                                              item: item,
                                              showFileName: true,
                                              onTap: () => _open(item),
                                            );
                                          },
                                        )
                                      : SliverLayoutBuilder(
                                          builder: (context, constraints) =>
                                              SliverGrid.builder(
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount:
                                                  (constraints.crossAxisExtent /
                                                          168)
                                                      .floor()
                                                      .clamp(1, 9),
                                              childAspectRatio: .61,
                                              mainAxisSpacing: 24,
                                              crossAxisSpacing: 18,
                                            ),
                                            itemCount: _results.length,
                                            itemBuilder: (_, index) {
                                              final item = _results[index];
                                              return _MediaTile(
                                                api: widget.api,
                                                item: item,
                                                onTap: () => _open(item),
                                              );
                                            },
                                          ),
                                        ),
                                ),
                                _block(Center(
                                  child: _loadingMore
                                      ? const CircularProgressIndicator()
                                      : TextButton.icon(
                                          onPressed: _hasMore && _error == null
                                              ? () =>
                                                  _fetch(_version, first: false)
                                              : null,
                                          icon: const Icon(Icons.expand_more),
                                          label: Text(
                                            _total == null
                                                ? '加载更多结果'
                                                : '已显示 ${_results.length} / $_total · 加载更多',
                                          ),
                                        ),
                                )),
                              ],
                              SliverToBoxAdapter(
                                child: SizedBox(
                                    height:
                                        MediaQuery.paddingOf(context).bottom),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                )),
      );

  Widget _block(Widget child) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 12),
        sliver: SliverToBoxAdapter(child: child),
      );
}

class _MediaTile extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  final VoidCallback onTap;
  const _MediaTile({
    required this.api,
    required this.item,
    required this.onTap,
  });
  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  bool hovered = false;
  JellyfinApi get api => widget.api;
  JellyfinItem get item => widget.item;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: widget.onTap,
        onHover: (value) => setState(() => hovered = value),
        mouseCursor: SystemMouseCursors.click,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      api.imageUrl(item.id).toString(),
                      headers: api.mediaHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Container(
                        color: CinemaGlassPalette.of(context).surface,
                        child: Icon(
                          item.type == 'MusicAlbum' ? Icons.album : Icons.movie,
                          size: 54,
                          color: CinemaGlassPalette.of(context).muted,
                        ),
                      ),
                    ),
                  ),
                  if (hovered)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: CinemaGlassPalette.of(context).accent,
                              width: 2),
                          borderRadius: BorderRadius.circular(12),
                          gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Color(0xA6000000)],
                          ),
                        ),
                        child: Align(
                          alignment: Alignment.bottomRight,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              item.playable
                                  ? Icons.play_circle_fill_rounded
                                  : Icons.arrow_circle_right_rounded,
                              size: 38,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (item.playbackPositionTicks > 0 &&
                      item.runTimeTicks != null &&
                      item.runTimeTicks! > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: (item.playbackPositionTicks / item.runTimeTicks!)
                            .clamp(0.0, 1.0),
                        minHeight: 4,
                        backgroundColor: Colors.black54,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 9),
            Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: hovered
                    ? CinemaGlassPalette.of(context).accent
                    : CinemaGlassPalette.of(context).foreground,
              ),
            ),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: CinemaGlassPalette.of(context).muted, fontSize: 12),
            ),
            if (item.fileName case final fileName? when item.playable)
              Tooltip(
                message: fileName,
                child: Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: CinemaGlassPalette.of(context).muted,
                      fontSize: 11),
                ),
              ),
          ],
        ),
      );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_palette.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_home.dart';

class MobileSearchPage extends StatefulWidget {
  const MobileSearchPage({
    super.key,
    required this.api,
    required this.details,
    this.library,
  });

  final JellyfinApi api;
  final Widget Function(JellyfinItem) details;
  final JellyfinLibrary? library;

  @override
  State<MobileSearchPage> createState() => _MobileSearchPageState();
}

class _MobileSearchPageState extends State<MobileSearchPage> {
  static const _limit = 24;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _items = <JellyfinItem>[];
  final _ids = <String>{};
  Timer? _debounce;
  var _generation = 0;
  var _offset = 0;
  var _term = '';
  var _busy = false;
  var _more = false;
  String? _error;
  JellyfinItem? _selected;

  void _change(String value) {
    final term = value.trim();
    if (term == _term) return;
    _debounce?.cancel();
    final generation = ++_generation;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _term = term;
      _items.clear();
      _ids.clear();
      _selected = null;
      _offset = 0;
      _error = null;
      _more = false;
      _busy = term.isNotEmpty;
    });
    if (term.isNotEmpty) {
      _debounce = Timer(
        const Duration(milliseconds: 300),
        () => unawaited(_fetch(generation)),
      );
    }
  }

  Future<void> _fetch(int generation) async {
    if (!mounted || generation != _generation || _term.isEmpty) return;
    final start = _offset;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.searchItems(
        _term,
        parentId: widget.library?.id,
        types: widget.library?.isMovies == true
            ? 'Movie,Video'
            : widget.library?.isSeries == true
                ? 'Series,Episode'
                : 'Movie,Series,Episode,Video',
        startIndex: start,
        limit: _limit,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        final fresh = result.items.where((item) => _ids.add(item.id)).toList();
        _items.addAll(fresh);
        final received = result.receivedCount ?? result.items.length;
        _offset = start + received;
        final total = result.total;
        _more = fresh.isNotEmpty &&
            (total == null ? received >= _limit : _offset < total);
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = '搜索失败，请检查 Jellyfin 连接。');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  void _submit(String _) {
    if (_debounce?.isActive == true) {
      _debounce!.cancel();
      unawaited(_fetch(_generation));
    }
  }

  void _open(JellyfinItem item, {required bool split}) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (split) {
      setState(() => _selected = item);
      return;
    }
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(item.seriesName ?? item.name)),
        body: widget.details(item),
      ),
    )));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CinemaPalette.libraryCanvas,
        appBar: AppBar(
          backgroundColor: CinemaPalette.librarySidebar,
          title: TextField(
            autofocus: true,
            controller: _input,
            textInputAction: TextInputAction.search,
            onChanged: _change,
            onSubmitted: _submit,
            decoration: InputDecoration(
              hintText: widget.library == null
                  ? '搜索电影、电视剧或单集'
                  : '搜索 ${widget.library!.name}',
              hintMaxLines: 1,
              border: InputBorder.none,
            ),
          ),
          actions: [
            if (_input.text.isNotEmpty)
              IconButton(
                tooltip: '清空搜索',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _input.clear();
                  _change('');
                },
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(builder: (context, size) {
            final split = CinemaBrowseLayout.androidUsesDetailPane(
              Size(size.maxWidth, MediaQuery.sizeOf(context).height),
            );
            final results = _results(split);
            if (!split) return results;
            return Row(children: [
              Expanded(flex: 3, child: results),
              const VerticalDivider(width: 1, color: cinemaGlass),
              Expanded(
                flex: 2,
                child: _selected == null
                    ? const Center(child: Text('选一项查看详情'))
                    : KeyedSubtree(
                        key: ValueKey(_selected!.id),
                        child: widget.details(_selected!),
                      ),
              ),
            ]);
          }),
        ),
      );

  Widget _results(bool split) {
    if (_term.isEmpty) return const Center(child: Text('输入片名，在 Jellyfin 中搜索'));
    if (_busy && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error == null && _items.isEmpty) {
      return const Center(child: Text('没找到匹配的影片或剧集'));
    }
    return ListView.builder(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
      itemCount: _items.length + 1,
      itemBuilder: (context, index) {
        if (index == _items.length) {
          if (_error != null) {
            return Center(
              child: TextButton.icon(
                onPressed: () => _fetch(_generation),
                icon: const Icon(Icons.refresh_rounded),
                label: Text('$_error 重试'),
              ),
            );
          }
          if (_busy) return const LinearProgressIndicator(minHeight: 2);
          if (!_more) return const SizedBox.shrink();
          return Center(
            child: TextButton(
              onPressed: () => _fetch(_generation),
              child: const Text('加载更多'),
            ),
          );
        }
        final item = _items[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            key: ValueKey('search-item-${item.id}'),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            selected: split && _selected?.id == item.id,
            selectedTileColor: cinemaGlass,
            leading: SizedBox(
              width: 41,
              height: 54,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: CinemaArtwork(api: widget.api, item: item, wide: false),
              ),
            ),
            title:
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [
                if (item.type == 'Episode' && item.seriesName != null)
                  item.seriesName!,
                item.subtitle,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open(item, split: split),
          ),
        );
      },
    );
  }
}

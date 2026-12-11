// Keep the existing Flutter Material import for SDK compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'jellyfin_api.dart';

class MusicLibraryView extends StatefulWidget {
  const MusicLibraryView({
    super.key,
    required this.api,
    required this.onOpen,
  });

  final JellyfinApi api;
  final ValueChanged<JellyfinItem> onOpen;

  @override
  State<MusicLibraryView> createState() => _MusicLibraryViewState();
}

class _MusicLibraryViewState extends State<MusicLibraryView> {
  static const _pageSize = 60;
  final _items = <JellyfinItem>[];
  final _ids = <String>{};
  String _type = 'MusicAlbum';
  String? _error;
  var _offset = 0;
  var _generation = 0;
  var _loading = false;
  var _hasMore = true;
  var _autoSwitch = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _select(String type) {
    if (type == _type) return;
    _generation++;
    _type = type;
    _offset = 0;
    _items.clear();
    _ids.clear();
    _loading = false;
    _hasMore = true;
    _load();
  }

  Future<void> _load() async {
    if (_loading || !_hasMore) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.api.fetchMusicPage(
        type: _type,
        startIndex: _offset,
        limit: _pageSize,
      );
      if (!mounted || generation != _generation) return;
      final count = page.receivedCount ?? page.items.length;
      if (_autoSwitch && _type == 'MusicAlbum' && _offset == 0 && count == 0) {
        _autoSwitch = false;
        _select('Audio');
        return;
      }
      setState(() {
        _offset += count;
        _items.addAll(page.items.where((item) => _ids.add(item.id)));
        _hasMore = count > 0 &&
            (page.total == null ? count >= _pageSize : _offset < page.total!);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '音乐加载失败：$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'MusicAlbum', label: Text('专辑')),
                  ButtonSegment(value: 'Audio', label: Text('歌曲')),
                ],
                selected: {_type},
                onSelectionChanged: (selection) {
                  _autoSwitch = false;
                  _select(selection.single);
                },
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView.builder(
              key: ValueKey(_type),
              padding: const EdgeInsets.symmetric(horizontal: 28),
              itemCount: _items.length + 1,
              itemBuilder: (context, index) {
                if (index < _items.length) {
                  final item = _items[index];
                  return ListTile(
                    leading: Icon(
                        item.isAudio ? Icons.music_note : Icons.album_outlined),
                    title: Text(item.name),
                    subtitle: Text(item.subtitle),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => widget.onOpen(item),
                  );
                }
                if (_error != null) {
                  return ListTile(
                    title: Text(_error!),
                    trailing:
                        TextButton(onPressed: _load, child: const Text('重试')),
                  );
                }
                if (!_loading && _hasMore) {
                  return Center(
                    child:
                        TextButton(onPressed: _load, child: const Text('加载更多')),
                  );
                }
                if (!_loading && _items.isEmpty) {
                  return Center(
                      child: Text(_type == 'Audio' ? '没有可见的歌曲' : '没有可见的专辑'));
                }
                return const SizedBox.shrink();
              },
            ),
          ),
        ],
      );
}

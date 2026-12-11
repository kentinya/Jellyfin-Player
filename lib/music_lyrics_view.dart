// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'music_lyrics.dart';

class MusicLyricsView extends StatefulWidget {
  const MusicLyricsView({
    super.key,
    required this.title,
    required this.reload,
    required this.position,
    required this.seek,
  });
  final String title;
  final Future<List<MusicLyricLine>> Function() reload;
  final Duration position;
  final ValueChanged<Duration>? seek;

  @override
  State<MusicLyricsView> createState() => _MusicLyricsViewState();
}

class _MusicLyricsViewState extends State<MusicLyricsView> {
  late var _future = widget.reload();
  final _keys = <int, GlobalKey>{};
  final _scroll = ScrollController();
  int? _lastActive;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _follow(int index) {
    if (_lastActive == index) return;
    _lastActive = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lastActive != index) return;
      final line = _keys[index]?.currentContext;
      if (line != null) {
        Scrollable.ensureVisible(line,
            alignment: .34,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOut);
      } else if (_scroll.hasClients && widget.position == Duration.zero) {
        _scroll.jumpTo(0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
        child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .74,
      child: Column(children: [
        ListTile(
          leading:
              Icon(Icons.lyrics_outlined, color: theme.colorScheme.primary),
          title: Text('歌词', style: theme.textTheme.titleLarge),
          subtitle:
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: IconButton(
            tooltip: '关闭歌词',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        const Divider(height: 1),
        Expanded(
            child: FutureBuilder<List<MusicLyricLine>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                  child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('歌词加载失败：${snapshot.error}',
                          textAlign: TextAlign.center)),
                  TextButton(
                      onPressed: () => setState(() {
                            _lastActive = null;
                            _keys.clear();
                            _future = widget.reload();
                          }),
                      child: const Text('重试')),
                ],
              ));
            }
            final lines = snapshot.data ?? const <MusicLyricLine>[];
            if (lines.where((line) => line.text.trim().isNotEmpty).isEmpty) {
              return const Center(child: Text('Jellyfin 没有返回这首歌的歌词'));
            }
            final active = MusicLyricLine.activeIndex(lines, widget.position);
            _follow(active);
            return SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 54),
              child: Center(
                  child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(children: [
                  for (var i = 0; i < lines.length; i++)
                    if (lines[i].text.trim().isNotEmpty)
                      InkWell(
                        key: _keys.putIfAbsent(i, GlobalKey.new),
                        borderRadius: BorderRadius.circular(12),
                        onTap: widget.seek == null || lines[i].start == null
                            ? null
                            : () => widget.seek!(lines[i].start!),
                        child: Container(
                          width: double.infinity,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: i == active
                                ? theme.colorScheme.primaryContainer
                                : null,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(lines[i].text,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: i == active
                                    ? theme.colorScheme.onPrimaryContainer
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: i == active
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              )),
                        ),
                      ),
                ]),
              )),
            );
          },
        )),
      ]),
    ));
  }
}

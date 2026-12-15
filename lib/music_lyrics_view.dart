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
    this.artist,
    this.album,
    this.artwork,
    this.showingQueue,
    this.queue,
    this.queueCount = 0,
  });
  final String title;
  final String? artist, album;
  final Widget? artwork;
  final Future<List<MusicLyricLine>> Function() reload;
  final Duration position;
  final ValueChanged<Duration>? seek;
  final ValueNotifier<bool>? showingQueue;
  final Widget? queue;
  final int queueCount;

  @override
  State<MusicLyricsView> createState() => _MusicLyricsViewState();
}

class _MusicLyricsViewState extends State<MusicLyricsView> {
  static const _accent = Color(0xFFA8CDFF);
  static const _quiet = Color(0xFF9EA9B8);
  static const _bright = Color(0xFFF3F6FB);
  static const _rule = Color(0x278393A7);

  late var _future = widget.reload();
  final _keys = <int, GlobalKey>{};
  final _scroll = ScrollController();
  int? _lastActive;
  bool _following = true;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _follow(int index, {bool force = false}) {
    if (!_following || (!force && _lastActive == index)) return;
    _lastActive = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_following || _lastActive != index) return;
      final line = _keys[index]?.currentContext;
      if (line != null) {
        Scrollable.ensureVisible(
          line,
          alignment: .33,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      } else if (_scroll.hasClients && widget.position == Duration.zero) {
        _scroll.jumpTo(0);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF121419),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              colors: [Color(0xFF263750), Color(0xFF191F2A), Color(0xFF121419)],
              center: Alignment(-.8, -.65),
              radius: 1.24,
              stops: [0, .42, 1],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(builder: (context, size) {
              final wide = size.maxWidth >= 710 && size.maxHeight >= 350;
              final panel = _detailPanel(wide: wide);
              return Column(children: [
                _topBar(context, wide),
                Expanded(
                  child: wide
                      ? Row(children: [
                          SizedBox(
                            width: (size.maxWidth * .42).clamp(284.0, 540.0),
                            child: _recordPane(size.maxHeight),
                          ),
                          const VerticalDivider(
                              width: 1,
                              color: _rule,
                              indent: 18,
                              endIndent: 20),
                          Expanded(child: panel),
                        ])
                      : Column(children: [
                          _compactTrack(),
                          Expanded(child: panel),
                        ]),
                ),
              ]);
            }),
          ),
        ),
      );

  Widget _topBar(BuildContext context, bool wide) => Padding(
        padding: EdgeInsets.fromLTRB(wide ? 26 : 12, 7, wide ? 18 : 8, 4),
        child: Row(children: [
          const Icon(Icons.graphic_eq_rounded, color: _accent, size: 18),
          const SizedBox(width: 10),
          const Expanded(
            child: Text('正在播放',
                style: TextStyle(
                    color: _bright, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          if (widget.showingQueue case final selection?)
            ValueListenableBuilder<bool>(
              valueListenable: selection,
              builder: (context, queue, _) => SegmentedButton<bool>(
                key: const ValueKey('music-now-playing-tabs'),
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: WidgetStateProperty.resolveWith((states) =>
                      states.contains(WidgetState.selected) ? _accent : _quiet),
                  backgroundColor: WidgetStateProperty.resolveWith((states) =>
                      states.contains(WidgetState.selected)
                          ? const Color(0xFF29384B)
                          : const Color(0xFF1B2028)),
                  side: const WidgetStatePropertyAll(BorderSide(color: _rule)),
                ),
                segments: const [
                  ButtonSegment(value: false, label: Text('歌词')),
                  ButtonSegment(value: true, label: Text('队列')),
                ],
                selected: {queue},
                onSelectionChanged: (values) => selection.value = values.single,
              ),
            ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '关闭正在播放',
            icon: const Icon(Icons.keyboard_arrow_down_rounded, color: _quiet),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      );

  Widget _detailPanel({required bool wide}) {
    final lyrics = _lyricsPane(wide: wide);
    final selection = widget.showingQueue;
    final queue = widget.queue;
    if (selection == null || queue == null) return lyrics;
    return ValueListenableBuilder<bool>(
      valueListenable: selection,
      builder: (context, showingQueue, _) => IndexedStack(
        sizing: StackFit.expand,
        index: showingQueue ? 1 : 0,
        children: [
          lyrics,
          Padding(
            padding: EdgeInsets.fromLTRB(wide ? 31 : 16, 2, wide ? 30 : 16, 13),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 10, 0, 9),
                child: Text('播放队列 · ${widget.queueCount} 首',
                    style: const TextStyle(
                        color: _bright,
                        fontSize: 19,
                        fontWeight: FontWeight.w700)),
              ),
              const Divider(height: 1, color: _rule),
              const SizedBox(height: 8),
              Expanded(child: queue),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _cover(double side) => SizedBox.square(
        dimension: side,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(side > 80 ? 20 : 12),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: .34),
                  blurRadius: side > 80 ? 28 : 8,
                  offset: const Offset(0, 7))
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(side > 80 ? 20 : 12),
            child: widget.artwork ??
                DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF405978), Color(0xFF233149)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Center(
                      child: Icon(Icons.album_rounded,
                          size: side * .43, color: _accent)),
                ),
          ),
        ),
      );

  String get _metadata => [widget.artist, widget.album]
      .whereType<String>()
      .where((value) => value.trim().isNotEmpty)
      .toSet()
      .join('  ·  ');

  Widget _recordPane(double height) {
    final art = (height - 185).clamp(144.0, 330.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 2, 23, 12),
      child: Center(
          child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _cover(art),
          const SizedBox(height: 22),
          Text(widget.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: _bright,
                  fontSize: 25,
                  height: 1.18,
                  fontWeight: FontWeight.w800)),
          if (_metadata.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(_metadata,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _quiet, fontSize: 13)),
            ),
        ]),
      )),
    );
  }

  Widget _compactTrack() => Padding(
        padding: const EdgeInsets.fromLTRB(17, 5, 9, 12),
        child: Row(children: [
          _cover(48),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: _bright,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                if (_metadata.isNotEmpty)
                  Text(_metadata,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _quiet, fontSize: 12)),
              ])),
        ]),
      );

  Widget _lyricsPane({required bool wide}) =>
      FutureBuilder<List<MusicLyricLine>>(
        future: _future,
        builder: (context, snapshot) {
          final lines = snapshot.data ?? const <MusicLyricLine>[];
          final timed = lines
              .any((line) => line.start != null && line.text.trim().isNotEmpty);
          final active = MusicLyricLine.activeIndex(lines, widget.position);
          return Padding(
            padding: EdgeInsets.fromLTRB(wide ? 31 : 16, 2, wide ? 30 : 16, 13),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Text('歌词',
                        style: TextStyle(
                            color: _bright,
                            fontWeight: FontWeight.w800,
                            fontSize: 19)),
                    const Spacer(),
                    if (timed)
                      TextButton.icon(
                        onPressed: () {
                          setState(() => _following = !_following);
                          if (_following) _follow(active, force: true);
                        },
                        style: TextButton.styleFrom(
                            foregroundColor: _following ? _accent : _quiet),
                        icon: Icon(
                            _following
                                ? Icons.my_location
                                : Icons.location_searching,
                            size: 15),
                        label: Text(_following ? '正在跟随' : '重新跟随'),
                      ),
                  ]),
                  const Divider(height: 1, color: _rule),
                  Expanded(
                      child: _lyricsBody(snapshot, lines, active, timed, wide)),
                ]),
          );
        },
      );

  Widget _lyricsBody(AsyncSnapshot<List<MusicLyricLine>> snapshot,
      List<MusicLyricLine> lines, int active, bool timed, bool wide) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    if (snapshot.hasError) {
      return _empty(
        Icons.cloud_off_rounded,
        '歌词没加载出来',
        '${snapshot.error}',
        action: TextButton(
            onPressed: () => setState(() {
                  _lastActive = null;
                  _keys.clear();
                  _future = widget.reload();
                }),
            child: const Text('重试')),
      );
    }
    if (!lines.any((line) => line.text.trim().isNotEmpty)) {
      return _empty(
          Icons.lyrics_outlined, '这首歌还没有歌词', '播放器会显示 Jellyfin 已有的歌词。');
    }
    if (timed) _follow(active);
    return LayoutBuilder(builder: (context, box) {
      return ShaderMask(
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent
          ],
          stops: [0, .07, .87, 1],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: Listener(
          onPointerSignal: (_) {
            if (timed && _following) setState(() => _following = false);
          },
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (event) {
              if (event.dragDetails != null && timed && _following) {
                setState(() => _following = false);
              }
              return false;
            },
            child: SingleChildScrollView(
              controller: _scroll,
              padding: EdgeInsets.only(
                top: timed ? (box.maxHeight * .32).clamp(22.0, 135.0) : 22,
                bottom: timed ? box.maxHeight * .59 : 28,
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < lines.length; i++)
                      if (lines[i].text.trim().isNotEmpty)
                        _line(context, lines[i], i, active, timed, wide),
                  ]),
            ),
          ),
        ),
      );
    });
  }

  Widget _line(BuildContext context, MusicLyricLine line, int index, int active,
      bool timed, bool wide) {
    final selected = index == active;
    return InkWell(
      key: _keys.putIfAbsent(index, GlobalKey.new),
      borderRadius: BorderRadius.circular(7),
      onTap: widget.seek == null || line.start == null
          ? null
          : () {
              final shouldResume = !_following;
              if (shouldResume) {
                setState(() => _following = true);
                _lastActive = null;
              }
              widget.seek!(line.start!);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.only(top: wide ? 6 : 4, right: 12),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 3,
              height: wide ? 23 : 18,
              decoration: BoxDecoration(
                color: selected ? _accent : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          Expanded(
              child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 210),
            style: DefaultTextStyle.of(context).style.copyWith(
                  color: selected
                      ? _bright
                      : timed
                          ? _quiet
                          : _bright,
                  fontSize: wide ? 28 : 22,
                  height: 1.34,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  shadows: selected
                      ? const [Shadow(color: Color(0x55426692), blurRadius: 12)]
                      : const [],
                ),
            child: Text(line.text),
          )),
        ]),
      ),
    );
  }

  Widget _empty(IconData icon, String title, String subtitle,
          {Widget? action}) =>
      Center(
          child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: _accent, size: 32),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: _bright, fontWeight: FontWeight.w700, fontSize: 18)),
          const SizedBox(height: 7),
          Text(subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _quiet)),
          if (action != null) action,
        ]),
      ));
}

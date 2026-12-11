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
    this.duration = Duration.zero,
    this.playing = false,
    this.togglePlayback,
    this.previous,
    this.next,
  });
  final String title;
  final String? artist, album;
  final Widget? artwork;
  final Future<List<MusicLyricLine>> Function() reload;
  final Duration position, duration;
  final ValueChanged<Duration>? seek;
  final bool playing;
  final VoidCallback? togglePlayback, previous, next;

  @override
  State<MusicLyricsView> createState() => _MusicLyricsViewState();
}

class _MusicLyricsViewState extends State<MusicLyricsView> {
  static const _accent = Color(0xFFD3C3FF);
  static const _quiet = Color(0xFFB6AEC9);
  static const _bright = Color(0xFFF7F3FF);
  static const _rule = Color(0x277D6D9F);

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
  Widget build(BuildContext context) => SafeArea(
        minimum: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1160, maxHeight: 800),
            child: FractionallySizedBox(
              widthFactor: 1,
              heightFactor: .92,
              child: Material(
                color: const Color(0xFF151320),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                  side: const BorderSide(color: Color(0xFF413755)),
                ),
                clipBehavior: Clip.antiAlias,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(
                      colors: [
                        Color(0xFF3E2A61),
                        Color(0xFF211B32),
                        Color(0xFF14121F)
                      ],
                      center: Alignment(-.95, -.7),
                      radius: 1.2,
                      stops: [0, .46, 1],
                    ),
                  ),
                  child: LayoutBuilder(builder: (context, size) {
                    final wide = size.maxWidth >= 700 && size.maxHeight >= 380;
                    return Column(children: [
                      _topBar(context, wide),
                      Expanded(
                          child: wide
                              ? Row(children: [
                                  SizedBox(
                                    width: (size.maxWidth * .35)
                                        .clamp(238.0, 350.0),
                                    child: _recordPane(size.maxHeight),
                                  ),
                                  const VerticalDivider(
                                      width: 1,
                                      thickness: 1,
                                      color: _rule,
                                      indent: 14,
                                      endIndent: 26),
                                  Expanded(child: _lyricsPane(wide: true)),
                                ])
                              : Column(children: [
                                  _compactTrack(),
                                  Expanded(child: _lyricsPane(wide: false)),
                                ])),
                    ]);
                  }),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _topBar(BuildContext context, bool wide) => Padding(
        padding: EdgeInsets.fromLTRB(
            wide ? 30 : 16, wide ? 12 : 5, wide ? 17 : 8, 4),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0x287F5DBD),
              borderRadius: BorderRadius.circular(9),
            ),
            child:
                const Icon(Icons.graphic_eq_rounded, color: _accent, size: 16),
          ),
          const SizedBox(width: 10),
          const Text('正在播放',
              style: TextStyle(
                  color: _bright, fontSize: 14, fontWeight: FontWeight.w700)),
          const Spacer(),
          IconButton(
            tooltip: '关闭歌词',
            icon: const Icon(Icons.close_rounded, color: _quiet),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      );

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
                      colors: [Color(0xFF7453AB), Color(0xFF30234D)],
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
    final art = (height - 320).clamp(92.0, 220.0);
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
          const SizedBox(height: 15),
          if (widget.duration > Duration.zero) _progress(),
          _transport(),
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
          _transport(compact: true),
        ]),
      );

  Widget _progress() {
    final progress = (widget.position.inMilliseconds /
            widget.duration.inMilliseconds.clamp(1, 1 << 52))
        .clamp(0.0, 1.0);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Column(children: [
        LinearProgressIndicator(
            value: progress,
            minHeight: 3,
            borderRadius: BorderRadius.circular(8),
            color: _accent,
            backgroundColor: _rule),
        const SizedBox(height: 5),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(_time(widget.position),
              style: const TextStyle(color: _quiet, fontSize: 11)),
          Text(_time(widget.duration),
              style: const TextStyle(color: _quiet, fontSize: 11)),
        ]),
      ]),
    );
  }

  Widget _transport({bool compact = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!compact)
            IconButton(
              tooltip: '歌词页上一首',
              onPressed: widget.previous,
              icon: const Icon(Icons.skip_previous_rounded, color: _quiet),
            ),
          IconButton.filled(
            tooltip: widget.playing ? '歌词页暂停' : '歌词页播放',
            onPressed: widget.togglePlayback,
            style: IconButton.styleFrom(
              backgroundColor: _accent,
              foregroundColor: const Color(0xFF251C39),
              minimumSize: const Size.square(38),
            ),
            icon: Icon(widget.playing
                ? Icons.pause_rounded
                : Icons.play_arrow_rounded),
          ),
          if (!compact)
            IconButton(
              tooltip: '歌词页下一首',
              onPressed: widget.next,
              icon: const Icon(Icons.skip_next_rounded, color: _quiet),
            ),
        ],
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
                          : const Color(0xFFEEE6FA),
                  fontSize: wide ? 28 : 22,
                  height: 1.34,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  shadows: selected
                      ? const [Shadow(color: Color(0x556C46BE), blurRadius: 15)]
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

  String _time(Duration time) =>
      "${time.inMinutes}:${time.inSeconds.remainder(60).toString().padLeft(2, '0')}";
}

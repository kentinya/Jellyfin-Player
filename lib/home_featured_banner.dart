import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cinema_palette.dart';
import 'jellyfin_api.dart';
import 'screen_library_data.dart';

class HomeFeaturedBanner extends StatefulWidget {
  const HomeFeaturedBanner({
    super.key,
    required this.api,
    required this.items,
    required this.quickPlayId,
    required this.onOpen,
    required this.onPlay,
  });

  final JellyfinApi api;
  final List<JellyfinItem> items;
  final String? quickPlayId;
  final ValueChanged<JellyfinItem> onOpen, onPlay;

  @override
  State<HomeFeaturedBanner> createState() => _HomeFeaturedBannerState();
}

class _HomeFeaturedBannerState extends State<HomeFeaturedBanner> {
  final _pages = PageController();
  int _index = 0;

  @override
  void didUpdateWidget(HomeFeaturedBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= widget.items.length && widget.items.isNotEmpty) {
      _index = widget.items.length - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(_index);
      });
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int index) {
    if (!_pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(
        index,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final windowHeight = MediaQuery.sizeOf(context).height;
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 580;
        return ClipRect(
          child: SizedBox(
            height: compact
                ? 246
                : (windowHeight * .63).clamp(282.0, 520.0).toDouble(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pages,
                  itemCount: widget.items.length,
                  onPageChanged: (value) => setState(() => _index = value),
                  itemBuilder: (_, index) {
                    final item = widget.items[index];
                    final playable =
                        item.id == widget.quickPlayId && item.playable;
                    return _FeaturedSlide(
                      key: ValueKey('featured-${item.id}'),
                      api: widget.api,
                      item: item,
                      compact: compact,
                      playable: playable,
                      action: () =>
                          playable ? widget.onPlay(item) : widget.onOpen(item),
                    );
                  },
                ),
                if (widget.items.length > 1) ...[
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < widget.items.length; i++)
                          Semantics(
                            selected: i == _index,
                            child: IconButton(
                              tooltip: '切换到第 ${i + 1} 张海报',
                              onPressed: () => _go(i),
                              constraints: const BoxConstraints.tightFor(
                                  width: 22, height: 32),
                              padding: EdgeInsets.zero,
                              icon: Container(
                                width: i == _index ? 16 : 7,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: i == _index
                                      ? Colors.white
                                      : Colors.white38,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: Material(
                      color: const Color(0xD1101115),
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed:
                                _index > 0 ? () => _go(_index - 1) : null,
                            tooltip: '上一张海报',
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                          Text(
                            '${_index + 1} / ${widget.items.length}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                          IconButton(
                            onPressed: _index + 1 < widget.items.length
                                ? () => _go(_index + 1)
                                : null,
                            tooltip: '下一张海报',
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FeaturedSlide extends StatelessWidget {
  const _FeaturedSlide({
    super.key,
    required this.api,
    required this.item,
    required this.compact,
    required this.playable,
    required this.action,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final bool compact, playable;
  final VoidCallback action;

  @override
  Widget build(BuildContext context) {
    final name =
        item.seriesName?.isNotEmpty == true ? item.seriesName! : item.name;
    final detail =
        item.type == 'Episode' ? episodeShelfDetail(item) : item.subtitle;
    final artworkId = item.seriesId ?? item.id;
    final backdrop = NetworkImage(
      api.backdropUrl(artworkId).toString(),
      headers: api.mediaHeaders,
    );
    final poster = NetworkImage(
      api.imageUrl(artworkId, width: 850).toString(),
      headers: api.mediaHeaders,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        _FeaturedArtwork(
          key: ValueKey((backdrop, poster)),
          backdrop: backdrop,
          poster: poster,
        ),
        Positioned(
          top: 14,
          bottom: compact ? 46 : 54,
          left: compact ? 18 : 28,
          right: 16,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 250 : 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playable ? (item.hasResume ? '上次看到这里' : '接下来追') : '最近入库',
                    style: const TextStyle(
                      color: CinemaPalette.libraryAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    name,
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 24 : 38,
                      height: 1.08,
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  if (!compact && item.overview?.isNotEmpty == true) ...[
                    const SizedBox(height: 8),
                    Text(
                      item.overview!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        height: 1.35,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: action,
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: CinemaPalette.background,
                    ),
                    icon: Icon(
                      playable
                          ? Icons.play_arrow_rounded
                          : Icons.info_outline_rounded,
                    ),
                    label: Text(
                      playable ? (item.hasResume ? '继续播放' : '播放下一集') : '查看详情',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FeaturedArtwork extends StatefulWidget {
  const _FeaturedArtwork({
    required super.key,
    required this.backdrop,
    required this.poster,
  });

  final ImageProvider backdrop, poster;

  @override
  State<_FeaturedArtwork> createState() => _FeaturedArtworkState();
}

class _FeaturedArtworkState extends State<_FeaturedArtwork> {
  ImageStream? _stream;
  ImageInfo? _artwork;
  ui.Image? _composited;
  bool _usingPoster = false;

  late final _listener = ImageStreamListener(
    (artwork, _) {
      setState(() {
        _artwork?.dispose();
        _artwork = artwork;
        _composited?.dispose();
        _composited = null;
      });
    },
    reportErrors: false,
    onError: (_, __) {
      if (_usingPoster || !mounted) return;
      _usingPoster = true;
      _resolveArtwork();
    },
  );

  void _resolveArtwork() {
    final provider = _usingPoster ? widget.poster : widget.backdrop;
    final stream = provider.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _stream = stream;
    stream.addListener(_listener);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveArtwork();
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _artwork?.dispose();
    _composited?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      final width = (constraints.maxWidth * pixelRatio).ceil();
      final height = (constraints.maxHeight * pixelRatio).ceil();
      if (width == 0 || height == 0) return const SizedBox.shrink();
      // Combine the artwork and both full-width gradients so scrolling can
      // reuse a single opaque image.
      if (_composited?.width != width || _composited?.height != height) {
        _composited?.dispose();
        _composited =
            _renderBackdrop(width, height, _artwork?.image, _usingPoster);
      }
      return RawImage(
          image: _composited,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.low);
    });
  }
}

ui.Image _renderBackdrop(
    int width, int height, ui.Image? artwork, bool usingPoster) {
  final size = Size(width.toDouble(), height.toDouble());
  final bounds = Offset.zero & size;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(CinemaPalette.librarySidebar, BlendMode.src);
  if (artwork != null) {
    final sourceSize =
        Size(artwork.width.toDouble(), artwork.height.toDouble());
    final cropSize = applyBoxFit(BoxFit.cover, sourceSize, size).source;
    final alignment = usingPoster ? Alignment.topCenter : Alignment.centerRight;
    final crop = alignment.inscribe(cropSize, Offset.zero & sourceSize);
    canvas.drawImageRect(
        artwork, crop, bounds, Paint()..filterQuality = FilterQuality.low);
  }
  for (final gradient in const [
    LinearGradient(
      colors: [Color(0xF1111317), Color(0x99111317), Color(0x08111317)],
      stops: [0, .50, 1],
    ),
    LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Colors.transparent, CinemaPalette.libraryCanvas],
      stops: [.30, 1],
    ),
  ]) {
    canvas.drawRect(bounds, Paint()..shader = gradient.createShader(bounds));
  }
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(width, height);
  } finally {
    picture.dispose();
  }
}

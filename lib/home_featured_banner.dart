import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cinema_browse.dart';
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
    this.layout = CinemaBrowseLayout.desktop,
    this.canPlay,
    this.artwork,
  });

  final JellyfinApi api;
  final List<JellyfinItem> items;
  final String? quickPlayId;
  final ValueChanged<JellyfinItem> onOpen, onPlay;
  final CinemaBrowseLayout layout;
  final bool Function(JellyfinItem)? canPlay;
  final Widget Function(JellyfinItem item, int width)? artwork;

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
    final phone = widget.layout == CinemaBrowseLayout.phone;
    return LayoutBuilder(
      builder: (context, box) {
        final imageWidth =
            (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil()
                .clamp(640, 2560);
        return SizedBox(
          height: widget.layout.heroHeight(box.maxWidth, windowHeight),
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                key: const ValueKey('featured-carousel'),
                controller: _pages,
                scrollBehavior: cinemaHorizontalScroll(context),
                itemCount: widget.items.length,
                onPageChanged: (value) => setState(() => _index = value),
                itemBuilder: (_, index) {
                  final item = widget.items[index];
                  final playable = widget.canPlay?.call(item) ??
                      (item.id == widget.quickPlayId && item.playable);
                  return _FeaturedSlide(
                    key: ValueKey('featured-${item.id}'),
                    api: widget.api,
                    item: item,
                    phone: phone,
                    imageWidth: imageWidth,
                    customArtwork: widget.artwork,
                    play: playable ? () => widget.onPlay(item) : null,
                    details: () => widget.onOpen(item),
                  );
                },
              ),
              if (widget.items.length > 1)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        onPressed: _index > 0 ? () => _go(_index - 1) : null,
                        tooltip: '上一张海报',
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      for (var i = 0; i < widget.items.length; i++)
                        Semantics(
                          selected: i == _index,
                          child: IconButton(
                            key: ValueKey('featured-dot-$i'),
                            tooltip: '切换到第 ${i + 1} 张海报',
                            onPressed: () => _go(i),
                            constraints: BoxConstraints.tightFor(
                                width: phone ? 23 : 29, height: 44),
                            padding: EdgeInsets.zero,
                            icon: Container(
                              width: i == _index ? 9 : 6,
                              height: i == _index ? 9 : 6,
                              decoration: BoxDecoration(
                                color:
                                    i == _index ? Colors.white : Colors.white38,
                                shape: BoxShape.circle,
                              ),
                            ),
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
            ],
          ),
        );
      },
    );
  }
}

const _featuredFade = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x5A151B22),
      Color(0x0029323B),
      Color(0xDE29323B),
      CinemaPalette.libraryCanvas
    ],
    stops: [0, .32, .83, 1],
  ),
);

class _FeaturedSlide extends StatelessWidget {
  const _FeaturedSlide({
    super.key,
    required this.api,
    required this.item,
    required this.phone,
    required this.imageWidth,
    required this.customArtwork,
    required this.play,
    required this.details,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final bool phone;
  final int imageWidth;
  final Widget Function(JellyfinItem item, int width)? customArtwork;
  final VoidCallback? play;
  final VoidCallback details;

  @override
  Widget build(BuildContext context) {
    final name =
        item.seriesName?.isNotEmpty == true ? item.seriesName! : item.name;
    final detail = [
      if (item.type == 'Episode') episodeShelfDetail(item),
      if (item.year != null) '${item.year}',
      ...item.genres.take(3),
    ];
    final artworkId =
        item.seriesId?.isNotEmpty == true ? item.seriesId! : item.id;
    final backdrop = NetworkImage(
      api.backdropUrl(artworkId, width: imageWidth).toString(),
      headers: api.mediaHeaders,
    );
    final poster = NetworkImage(
      api.imageUrl(artworkId, width: 850).toString(),
      headers: api.mediaHeaders,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (customArtwork case final buildArtwork?) ...[
          buildArtwork(item, imageWidth),
          const DecoratedBox(decoration: _featuredFade),
        ] else
          _FeaturedArtwork(
            key: ValueKey((backdrop, poster)),
            backdrop: backdrop,
            poster: poster,
          ),
        Positioned(
          top: 42,
          bottom: 40,
          left: 14,
          right: 14,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: (MediaQuery.sizeOf(context).width - 28)
                      .clamp(200.0, 920.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: phone ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: phone ? 28 : 40,
                          height: 1.1,
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          shadows: const [
                            Shadow(blurRadius: 12, color: Colors.black87)
                          ],
                        ),
                      ),
                      const SizedBox(height: 7),
                      if (item.communityRating != null || detail.isNotEmpty)
                        Text.rich(
                          TextSpan(children: [
                            if (item.communityRating case final rating?)
                              TextSpan(
                                text: '★ ${rating.toStringAsFixed(1)}  ',
                                style:
                                    const TextStyle(color: Color(0xFFFF8291)),
                              ),
                            TextSpan(text: detail.join(' · ')),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                      if (item.overview?.trim().isNotEmpty == true) ...[
                        const SizedBox(height: 5),
                        Text(
                          item.overview!,
                          maxLines: phone ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                              height: 1.35),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (play != null)
                            FilledButton.icon(
                              key: const ValueKey('featured-play'),
                              onPressed: play,
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: CinemaPalette.background,
                              ),
                              icon: const Icon(Icons.play_arrow_rounded,
                                  size: 20),
                              label: Text(item.hasResume ? '继续播放' : '播放'),
                            ),
                          if (play != null) const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: details,
                            icon: const Icon(Icons.info_outline_rounded,
                                size: 18),
                            label: const Text('查看详情'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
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
      // Combine the artwork and gradient so scrolling can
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
    final alignment = usingPoster ? Alignment.topCenter : Alignment.center;
    final crop = alignment.inscribe(cropSize, Offset.zero & sourceSize);
    canvas.drawImageRect(
        artwork, crop, bounds, Paint()..filterQuality = FilterQuality.low);
  }
  canvas.drawRect(
    bounds,
    Paint()..shader = _featuredFade.gradient!.createShader(bounds),
  );
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(width, height);
  } finally {
    picture.dispose();
  }
}

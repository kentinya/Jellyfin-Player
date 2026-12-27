import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/cinema_palette.dart';
import 'package:jellyfin_universal_player/home_featured_banner.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'package:jellyfin_universal_player/screen_library_data.dart';

import 'mobile_lan_http.dart';

class MobileServerAvatar extends StatelessWidget {
  const MobileServerAvatar({super.key, required this.image});

  static const size = 44.0;
  static const glassInset = 3.0;
  final Future<Uint8List?> image;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final fallback = ColoredBox(
      color: palette.selection,
      child: Center(
        child: Icon(Icons.person_rounded, color: palette.foreground, size: 21),
      ),
    );
    return SizedBox.square(
      dimension: size,
      child: Padding(
        padding: const EdgeInsets.all(glassInset),
        child: CinemaGlassPane(
          radius: size / 2 - glassInset,
          shadow: false,
          blur: true,
          opacity: palette.isDark ? .33 : .44,
          child: Padding(
            padding: const EdgeInsets.all(glassInset),
            child: ClipOval(
              child: FutureBuilder(
                future: image,
                builder: (_, avatar) => avatar.data == null
                    ? fallback
                    : Image.memory(
                        avatar.data!,
                        fit: BoxFit.cover,
                        cacheWidth: 128,
                        excludeFromSemantics: true,
                        errorBuilder: (_, __, ___) => fallback,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String artId(JellyfinItem item) =>
    item.seriesId?.isNotEmpty == true ? item.seriesId! : item.id;

Widget _artwork(JellyfinApi api, Uri url, Widget Function() fallback,
    {Alignment alignment = Alignment.center, bool easeIn = false}) {
  final MobileLanMedia source;
  try {
    source = MobileLanMedia.resolve(api, url, image: true);
  } catch (_) {
    return fallback();
  }
  return Image.network(
    source.url.toString(),
    headers: source.headers,
    excludeFromSemantics: true,
    fit: BoxFit.cover,
    alignment: alignment,
    width: double.infinity,
    height: double.infinity,
    frameBuilder: easeIn
        ? (context, child, frame, synchronous) => synchronous ||
                MediaQuery.disableAnimationsOf(context)
            ? child
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                child: child,
              )
        : null,
    errorBuilder: (_, __, ___) => fallback(),
  );
}

class CinemaArtwork extends StatelessWidget {
  const CinemaArtwork({
    super.key,
    required this.api,
    required this.item,
    required this.wide,
    this.width = 480,
    this.showFallbackIcon = true,
    this.preferPoster = false,
    this.easeIn = false,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final bool wide, preferPoster;
  final int width;
  final bool showFallbackIcon;
  final bool easeIn;

  @override
  Widget build(BuildContext context) {
    final id = artId(item);
    final fallback = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF2C415E), Color(0xFF121925)],
        ),
      ),
      child: showFallbackIcon
          ? const Center(
              child: Icon(Icons.movie_outlined,
                  color: Color(0xFF8298B8), size: 28),
            )
          : null,
    );
    Widget primary() => _artwork(
        api, api.imageUrl(id, width: wide ? 450 : width), () => fallback,
        alignment: Alignment.topCenter, easeIn: easeIn);
    if (preferPoster) {
      return _artwork(
        api,
        api.imageUrl(id, width: width),
        () => _artwork(api, api.backdropUrl(id, width: width), () => fallback,
            easeIn: easeIn),
        alignment: Alignment.topCenter,
        easeIn: easeIn,
      );
    }
    return wide
        ? _artwork(api, api.backdropUrl(id, width: width), primary,
            easeIn: easeIn)
        : primary();
  }
}

/// Detail-page atmosphere uses real artwork, but never draws a placeholder
/// icon or a default poster gradient behind the page.
class CinemaMediaBackdrop extends StatelessWidget {
  const CinemaMediaBackdrop({
    super.key,
    required this.api,
    required this.item,
    required this.width,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final int width;

  @override
  Widget build(BuildContext context) {
    final backdropId = artId(item);
    Widget empty() => const SizedBox.expand();
    Widget backdrop(Widget Function() fallback) =>
        _artwork(api, api.backdropUrl(backdropId, width: width), fallback,
            easeIn: true);
    Widget cover(Widget Function() fallback) => _artwork(
          api,
          api.imageUrl(item.id, width: width),
          fallback,
          alignment: Alignment.topCenter,
          easeIn: true,
        );
    // An episode thumbnail is more specific than the show's shared backdrop.
    return backdropId == item.id
        ? backdrop(() => cover(empty))
        : cover(() => backdrop(empty));
  }
}

class CinemaHome extends StatelessWidget {
  const CinemaHome({
    super.key,
    required this.api,
    required this.layout,
    required this.controller,
    required this.onRefresh,
    required this.resume,
    required this.next,
    required this.libraries,
    required this.recent,
    required this.retryRecent,
    required this.play,
    required this.details,
    required this.openLibrary,
    required this.headerInset,
    this.notice,
  });

  final JellyfinApi api;
  final CinemaBrowseLayout layout;
  final ScrollController controller;
  final RefreshCallback onRefresh;
  final List<JellyfinItem> resume, next;
  final List<JellyfinLibrary> libraries;
  final Future<List<JellyfinItem>> Function(JellyfinLibrary) recent;
  final ValueChanged<String> retryRecent;
  final ValueChanged<JellyfinItem> play, details;
  final ValueChanged<JellyfinLibrary> openLibrary;
  final double headerInset;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final videoLibraries =
        libraries.where((library) => !library.isMusic).toList();
    final watch = buildHomeWatchShelves(resume, next);
    return RefreshIndicator(
      onRefresh: onRefresh,
      edgeOffset: headerInset,
      child: CustomScrollView(
        key: const PageStorageKey('mobile-cinema-home'),
        controller: controller,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
              child: _featured(
            watch.resume.firstOrNull ?? watch.next.firstOrNull,
            videoLibraries,
          )),
          if (notice case final message?)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(layout.inset),
                child: Text(message,
                    style: TextStyle(
                        color: CinemaGlassPalette.of(context).warning)),
              ),
            ),
          if (watch.resume.isNotEmpty)
            SliverToBoxAdapter(
                child: _shelf(
              '继续观看',
              watch.resume.take(12).toList(),
              wide: true,
              quickPlay: true,
            )),
          if (watch.next.isNotEmpty)
            SliverToBoxAdapter(
                child: _shelf(
              '接下来观看',
              watch.next.take(12).toList(),
              wide: true,
              quickPlay: true,
            )),
          if (libraries.isNotEmpty)
            SliverToBoxAdapter(
              child: CinemaLibraryShelf(
                layout: layout,
                libraries: libraries,
                artwork: (library, width) => _artwork(
                    api,
                    api.imageUrl(library.id, width: width),
                    () => cinemaLibraryPlaceholder(library)),
                onOpen: openLibrary,
              ),
            ),
          SliverList.builder(
            itemCount: videoLibraries.length,
            itemBuilder: (_, index) => _recentShelf(videoLibraries[index]),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: 14 + MediaQuery.paddingOf(context).bottom),
          ),
        ],
      ),
    );
  }

  Widget _featured(JellyfinItem? resume, List<JellyfinLibrary> libraries) =>
      FutureBuilder<List<JellyfinItem>>(
        key: ValueKey(libraries.firstOrNull?.id),
        future: libraries.firstOrNull == null ? null : recent(libraries.first),
        builder: (context, first) => FutureBuilder<List<JellyfinItem>>(
          key: ValueKey(libraries.length < 2 ? null : libraries[1].id),
          future: libraries.length < 2 ? null : recent(libraries[1]),
          builder: (context, second) {
            final seen = <String>{};
            final items = [
              if (resume != null) resume,
              ...(first.data ?? const <JellyfinItem>[])
                  .take(libraries.length < 2 ? 5 : 3),
              ...(second.data ?? const <JellyfinItem>[]).take(2),
            ].where((item) => seen.add(artId(item))).take(5).toList();
            if (items.isEmpty) {
              final loading = [first, second].any((snapshot) =>
                  snapshot.connectionState == ConnectionState.waiting);
              return Padding(
                padding: EdgeInsets.fromLTRB(
                    layout.inset, headerInset + 20, layout.inset, 16),
                child: Center(
                  child: loading
                      ? const SizedBox.square(
                          dimension: 28,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text('还没有可展示的影片',
                          style: TextStyle(
                              color: CinemaGlassPalette.of(context).muted)),
                ),
              );
            }
            final preferPoster = layout == CinemaBrowseLayout.phone &&
                MediaQuery.orientationOf(context) == Orientation.portrait;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: HomeFeaturedBanner(
                api: api,
                layout: layout,
                items: items,
                quickPlayId: resume?.id,
                canPlay: (item) => item.playable && !item.isAudio,
                onOpen: details,
                onPlay: play,
                preferPoster: preferPoster,
                artwork: (url) {
                  try {
                    final source =
                        MobileLanMedia.resolve(api, url, image: true);
                    return NetworkImage(source.url.toString(),
                        headers: source.headers);
                  } catch (_) {
                    return null;
                  }
                },
              ),
            );
          },
        ),
      );

  Widget _recentShelf(JellyfinLibrary library) =>
      FutureBuilder<List<JellyfinItem>>(
        key: ValueKey(library.id),
        future: recent(library),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done ||
              snapshot.data?.isNotEmpty == true) {
            return _shelf(library.name, snapshot.data,
                onMore: () => openLibrary(library));
          }
          return Padding(
            padding:
                EdgeInsets.fromLTRB(layout.inset, 0, layout.inset, layout.gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CinemaShelfHeading(library.name,
                    layout: layout, onMore: () => openLibrary(library)),
                if (snapshot.hasError)
                  TextButton.icon(
                    onPressed: () => retryRecent(library.id),
                    icon: const Icon(Icons.refresh),
                    label: const Text('加载失败，重试'),
                  )
                else
                  Text('暂无最近入库内容',
                      style: TextStyle(
                          color: CinemaGlassPalette.of(context).muted)),
              ],
            ),
          );
        },
      );

  Widget _shelf(String title, List<JellyfinItem>? items,
          {bool wide = false, bool quickPlay = false, VoidCallback? onMore}) =>
      LayoutBuilder(builder: (context, size) {
        final width = layout.cardWidth(size.maxWidth, wide: wide);
        final ratio = wide ? 16 / 9 : 2 / 3;
        final pixels =
            (width * MediaQuery.devicePixelRatioOf(context) / 64).ceil() * 64;
        return Padding(
          padding: EdgeInsets.only(bottom: layout.gap + 8),
          child: Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(layout.inset, 0, layout.inset, 7),
              child: CinemaShelfHeading(title,
                  layout: layout,
                  count: quickPlay ? items?.length : null,
                  onMore: onMore),
            ),
            SizedBox(
              height: width / ratio + 48,
              child: items == null
                  ? Padding(
                      padding: EdgeInsets.symmetric(horizontal: layout.inset),
                      child: const Align(
                        alignment: Alignment.topCenter,
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    )
                  : ListView.separated(
                      key: PageStorageKey('mobile-shelf-$title'),
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: layout.inset),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => SizedBox(width: layout.gap),
                      itemBuilder: (_, index) {
                        final item = items[index];
                        final showDetails = item.type == 'Episode' &&
                            item.seriesId?.trim().isNotEmpty == true;
                        return SizedBox(
                          width: width,
                          child: _HomeCard(
                            key: ValueKey('mobile-item-${item.id}'),
                            api: api,
                            item: item,
                            width: pixels,
                            wide: wide,
                            quickPlay: quickPlay,
                            onTap: () => quickPlay && !showDetails
                                ? play(item)
                                : details(item),
                            onQuickPlay: quickPlay && showDetails
                                ? () => play(item)
                                : null,
                          ),
                        );
                      },
                    ),
            ),
          ]),
        );
      });
}

class _HomeCard extends StatelessWidget {
  const _HomeCard({
    super.key,
    required this.api,
    required this.item,
    required this.width,
    required this.wide,
    required this.quickPlay,
    required this.onTap,
    this.onQuickPlay,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final int width;
  final bool wide, quickPlay;
  final VoidCallback onTap;
  final VoidCallback? onQuickPlay;

  @override
  Widget build(BuildContext context) {
    final duration = item.runTimeTicks;
    final remaining = duration == null
        ? null
        : (duration - item.playbackPositionTicks) / 600000000;
    final progress = duration != null && duration > 0 && item.hasResume
        ? (item.playbackPositionTicks / duration).clamp(0.0, 1.0)
        : null;
    final status = [
      if (item.type == 'Episode')
        item.subtitle
      else if (item.year != null)
        '${item.year}',
      if (item.hasResume && remaining != null && remaining > 0)
        '剩 ${remaining.ceil()} 分钟',
    ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(fit: StackFit.expand, children: [
                CinemaArtwork(api: api, item: item, wide: wide, width: width),
                if (item.played)
                  const Positioned(
                      top: 7,
                      right: 7,
                      child: CinemaArtBadge('✓', color: Color(0xDD28744D))),
                if (item.communityRating case final rating?
                    when progress == null)
                  Positioned(
                      bottom: 7,
                      right: 7,
                      child: CinemaArtBadge(rating.toStringAsFixed(1))),
                if (onQuickPlay != null)
                  Positioned(
                    bottom: 1,
                    left: 1,
                    child: IconButton(
                      tooltip: item.hasResume ? '继续播放此集' : '播放此集',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xBC101925),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onQuickPlay,
                      icon: const Icon(Icons.play_arrow_rounded, size: 19),
                    ),
                  )
                else if (quickPlay)
                  const Positioned(
                    bottom: 7,
                    left: 7,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: Color(0xBC101925),
                      child: Icon(Icons.play_arrow_rounded,
                          color: Colors.white, size: 17),
                    ),
                  ),
                if (progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      color: CinemaPalette.libraryAccent,
                      backgroundColor: Colors.black45,
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 5),
          Text(item.seriesName ?? item.name,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          if (status.isNotEmpty)
            Text(status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: CinemaGlassPalette.of(context).muted, fontSize: 12)),
        ],
      ),
    );
  }
}

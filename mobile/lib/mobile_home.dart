import 'package:flutter/material.dart';

import 'mobile_lan_http.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

const cinemaBase = Color(0xFF0B1017);
const cinemaGlass = Color(0xFF161E2C);
const cinemaAccent = Color(0xFFC2DCFF);

String artId(JellyfinItem item) => item.seriesId ?? item.id;

class CinemaArtwork extends StatelessWidget {
  const CinemaArtwork({
    super.key,
    required this.api,
    required this.item,
    required this.wide,
    this.width = 480,
    this.showFallbackIcon = true,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final bool wide;
  final int width;
  final bool showFallbackIcon;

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
    Widget request(Uri url, Widget onError) {
      final MobileLanMedia source;
      try {
        source = MobileLanMedia.resolve(api, url, image: true);
      } catch (_) {
        return onError;
      }
      return Image.network(
          source.url.toString(),
          headers: source.headers,
          excludeFromSemantics: true,
          fit: BoxFit.cover,
          alignment: wide ? Alignment.center : Alignment.topCenter,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (_, __, ___) => onError,
        );
    }
    final primary = request(api.imageUrl(id, width: 360), fallback);
    return wide ? request(api.backdropUrl(id, width: width), primary) : primary;
  }
}

class CinemaHome extends StatefulWidget {
  const CinemaHome({
    super.key,
    required this.api,
    required this.resume,
    required this.movies,
    required this.wide,
    required this.play,
    required this.details,
    required this.openMovies,
    required this.movieShelfActionLabel,
    this.notice,
  });

  final JellyfinApi api;
  final List<JellyfinItem> resume, movies;
  final bool wide;
  final ValueChanged<JellyfinItem> play, details;
  final VoidCallback openMovies;
  final String movieShelfActionLabel;
  final String? notice;

  @override
  State<CinemaHome> createState() => _CinemaHomeState();
}

class _CinemaHomeState extends State<CinemaHome> {
  int _slide = 0;

  @override
  Widget build(BuildContext context) {
    final resume = widget.resume;
    final movies = widget.movies;
    final seen = <String>{};
    final featured = [
      for (final item in [...resume, ...movies])
        if (item.playable && seen.add(artId(item))) item,
    ].take(5).toList();
    final index = _slide >= featured.length ? 0 : _slide;
    final item = featured.isEmpty ? null : featured[index];
    final inset = widget.wide ? 26.0 : 16.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(inset, 8, inset, 28),
      children: [
        if (widget.notice case final notice?) Text(notice),
        if (item == null)
          _EmptyHero(openMovies: widget.openMovies)
        else
          _Hero(
            api: widget.api,
            item: item,
            wide: widget.wide,
            index: index,
            count: featured.length,
            play: () => widget.play(item),
            details: () => widget.details(item),
            change: (delta) => setState(
              () => _slide = (index + delta) % featured.length,
            ),
          ),
        if (resume.isNotEmpty) ...[
          const SizedBox(height: 22),
          const _ShelfTitle(title: '继续观看'),
          const SizedBox(height: 10),
          SizedBox(
            height: widget.wide ? 170 : 143,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: resume.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _ResumeCard(
                key: ValueKey('mobile-item-${resume[i].id}'),
                api: widget.api,
                item: resume[i],
                width: widget.wide ? 222 : 174,
                onTap: () => widget.play(resume[i]),
              ),
            ),
          ),
        ],
        if (movies.isNotEmpty) ...[
          const SizedBox(height: 16),
          _ShelfTitle(
            title: '电影库',
            onMore: widget.openMovies,
            actionLabel: widget.movieShelfActionLabel,
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: widget.wide ? 230 : 190,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: movies.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _MovieCard(
                api: widget.api,
                item: movies[i],
                width: widget.wide ? 126 : 100,
                onTap: () => widget.details(movies[i]),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ShelfTitle extends StatelessWidget {
  const _ShelfTitle({
    required this.title,
    this.onMore,
    this.actionLabel = '查看全部',
  });
  final String title;
  final VoidCallback? onMore;
  final String actionLabel;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(
            width: 3,
            height: 15,
            decoration: BoxDecoration(
              color: cinemaAccent,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 19)),
          ),
          if (onMore != null)
            TextButton(
              onPressed: onMore,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(actionLabel),
                const Icon(Icons.chevron_right_rounded, size: 17),
              ]),
            ),
        ],
      );
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.api,
    required this.item,
    required this.wide,
    required this.index,
    required this.count,
    required this.play,
    required this.details,
    required this.change,
  });

  final JellyfinApi api;
  final JellyfinItem item;
  final bool wide;
  final int index, count;
  final VoidCallback play, details;
  final ValueChanged<int> change;

  @override
  Widget build(BuildContext context) {
    final title = item.seriesName ?? item.name;
    return SizedBox(
      height: wide ? 345 : 296,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(23),
          border: Border.all(color: const Color(0xFF344259)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(fit: StackFit.expand, children: [
              CinemaArtwork(
                key: ValueKey(item.id),
                api: api,
                item: item,
                wide: true,
                width: wide ? 1280 : 780,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x0B0B1017),
                      Color(0x420B1017),
                      Color(0xF40B1017)
                    ],
                    stops: [0, .35, 1],
                  ),
                ),
              ),
              if (wide)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xB00B1017), Color(0x000B1017)],
                      stops: [0, .85],
                    ),
                  ),
                ),
              Positioned(
                top: 13,
                left: wide ? 24 : 14,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xD91A2331),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text(item.hasResume ? '接着看' : '精选',
                        style: const TextStyle(
                          color: cinemaAccent,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        )),
                  ),
                ),
              ),
              Positioned(
                left: wide ? 28 : 17,
                right: wide ? 28 : 17,
                bottom: wide ? 25 : 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: wide ? 42 : 31,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                        )),
                    const SizedBox(height: 6),
                    Text(item.subtitle,
                        style: const TextStyle(color: Color(0xFFDAE4F6))),
                    if (wide && item.overview != null) ...[
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 450),
                        child: Text(item.overview!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFFDAE4F6))),
                      ),
                    ],
                    const SizedBox(height: 13),
                    Row(
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('mobile-hero-play'),
                          style: FilledButton.styleFrom(
                            backgroundColor: cinemaAccent,
                            foregroundColor: cinemaBase,
                          ),
                          onPressed: play,
                          icon: const Icon(Icons.play_arrow_rounded, size: 20),
                          label: Text(item.hasResume ? '继续播放' : '播放'),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          tooltip: '影片详情',
                          onPressed: details,
                          icon:
                              const Icon(Icons.info_outline_rounded, size: 21),
                        ),
                        const Spacer(),
                        if (count > 1)
                          Flexible(
                            flex: 5,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: '上一张',
                                      onPressed: () => change(-1),
                                      icon: const Icon(
                                          Icons.chevron_left_rounded),
                                    ),
                                    Text('${index + 1} / $count',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFFDAE4F6))),
                                    IconButton(
                                      tooltip: '下一张',
                                      onPressed: () => change(1),
                                      icon: const Icon(
                                          Icons.chevron_right_rounded),
                                    ),
                                  ]),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _EmptyHero extends StatelessWidget {
  const _EmptyHero({required this.openMovies});
  final VoidCallback openMovies;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: cinemaGlass,
          borderRadius: BorderRadius.circular(23),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('还没有可展示的影片',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('播放过的影片会出现在首页。'),
          const SizedBox(height: 12),
          TextButton(onPressed: openMovies, child: const Text('查看电影库')),
        ]),
      );
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({
    super.key,
    required this.api,
    required this.item,
    required this.width,
    required this.onTap,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = item.runTimeTicks;
    final remaining = duration == null
        ? null
        : (duration - item.playbackPositionTicks) ~/ 600000000;
    final status = item.hasResume && remaining != null && remaining > 0
        ? '剩 $remaining 分钟'
        : item.subtitle;
    final progress = duration != null && duration > 0 && item.hasResume
        ? (item.playbackPositionTicks / duration).clamp(0.0, 1.0)
        : null;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(fit: StackFit.expand, children: [
                  CinemaArtwork(api: api, item: item, wide: true),
                  const Align(
                    alignment: Alignment.bottomLeft,
                    child: Padding(
                      padding: EdgeInsets.all(9),
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: Color(0xBC101925),
                        child: Icon(Icons.play_arrow_rounded,
                            color: Colors.white, size: 17),
                      ),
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
                        color: cinemaAccent,
                        backgroundColor: const Color(0x8A101925),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 5),
            Text(item.seriesName ?? item.name,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _MovieCard extends StatelessWidget {
  const _MovieCard(
      {required this.api,
      required this.item,
      required this.width,
      required this.onTap});
  final JellyfinApi api;
  final JellyfinItem item;
  final double width;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: width,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: CinemaArtwork(api: api, item: item, wide: false))),
            const SizedBox(height: 6),
            Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      );
}

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_media_details.dart';
import 'package:jellyfin_cinema_mobile/mobile_home.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

const _movie = JellyfinItem(
  id: 'movie',
  name: '大银幕测试电影',
  type: 'Movie',
  year: 2026,
  communityRating: 8.4,
  runTimeTicks: 72000000000,
  playbackPositionTicks: 18000000000,
  genres: ['冒险', '科幻'],
  overview: '这段简介专门用于验证海报、播放操作和剧情简介可以分区阅读。',
);
const _otherMovie = JellyfinItem(id: 'another', name: '另一部电影', type: 'Movie');
const _series = JellyfinItem(id: 'show', name: '连续剧测试', type: 'Series');
const _tabletHeader = ValueKey('mobile-tablet-detail-header');
const _cover = ValueKey('mobile-detail-cover');
const _capture = ValueKey('mobile-detail-test-capture');

JellyfinApi _api() => JellyfinApi()
  ..restoreSession(
    serverUrl: 'https://example.test/fin',
    savedToken: 'test-token',
    savedUserId: 'viewer',
    savedUsername: 'viewer',
  );

class _EpisodeApi extends JellyfinApi {
  _EpisodeApi({this.loadEpisodes}) {
    setServer('https://example.test');
  }

  final Future<List<JellyfinItem>> Function()? loadEpisodes;
  final episodes = [
    for (var season = 1; season <= 2; season++)
      for (var index = 1; index <= 40; index++)
        JellyfinItem(
            id: 's${season}e$index',
            name: '剧集 S$season E$index',
            type: 'Episode',
            parentIndexNumber: season,
            indexNumber: index),
  ];

  @override
  Future<List<JellyfinItem>> fetchSeriesEpisodes(String seriesId) async {
    expect(seriesId, _series.id);
    if (loadEpisodes case final load?) return load();
    return episodes;
  }
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

ImageInfo _artworkFrame(Color color) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(24, 24);
  picture.dispose();
  return ImageInfo(image: image);
}

void _cacheArtwork(JellyfinApi api, Uri uri, Future<ImageInfo> image) {
  final cache = PaintingBinding.instance.imageCache;
  final provider = NetworkImage(uri.toString(), headers: api.mediaHeaders);
  cache.putIfAbsent(
    provider,
    () => OneFrameImageStreamCompleter(image),
  );
  addTearDown(() => cache.evict(provider));
}

void _seedArtwork(JellyfinApi api, Uri uri, Color color) =>
    _cacheArtwork(api, uri, SynchronousFuture(_artworkFrame(color)));

Future<int> _pixel(WidgetTester tester, Offset position) async {
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_capture));
  final result = await tester.runAsync(() async {
    final image = boundary.toImageSync();
    try {
      final rgba =
          (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      return rgba.getUint32(
          (image.width * position.dy.toInt() + position.dx.toInt()) * 4);
    } finally {
      image.dispose();
    }
  });
  return result!;
}

Widget _detail(
  JellyfinApi api, {
  JellyfinItem item = _movie,
  CinemaGlassPalette palette = CinemaGlassPalette.dark,
  double? paneWidth,
  bool highContrast = false,
  ValueChanged<JellyfinItem>? play,
  String? currentEpisodeId,
}) =>
    MaterialApp(
      theme: palette.theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(highContrast: highContrast),
        child: child!,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: paneWidth ?? double.infinity,
            height: double.infinity,
            child: RepaintBoundary(
              key: _capture,
              child: MobileMediaDetails(
                key: ValueKey(item.id),
                api: api,
                item: item,
                currentEpisodeId: currentEpisodeId,
                play: play ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('a fast episode request shows the list without a loading bar',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    final response = Completer<List<JellyfinItem>>();
    final api = _EpisodeApi(loadEpisodes: () => response.future);
    addTearDown(api.dispose);
    final loading = find.byType(LinearProgressIndicator);
    final episode = find.byKey(const ValueKey('mobile-detail-episode-s1e1'));
    final heading = find.text('剧集');
    final seasons = find.byType(ChoiceChip);
    await tester.pumpWidget(_detail(api, item: _series));
    expect(loading, findsNothing);
    expect(episode, findsNothing);
    await tester.pump(const Duration(milliseconds: 299));
    expect(loading, findsNothing);
    expect(heading, findsNothing);
    expect(seasons, findsNothing);
    response.complete(api.episodes);
    await tester.pump();
    expect(episode, findsOneWidget);
    expect(heading, findsOneWidget);
    expect(seasons, findsNWidgets(2));
    expect(loading, findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(loading, findsNothing);
  });

  testWidgets('a response just after the loading threshold does not flash',
      (tester) async {
    _viewport(tester, const Size(800, 1024));
    final response = Completer<List<JellyfinItem>>();
    final api = _EpisodeApi(loadEpisodes: () => response.future);
    addTearDown(api.dispose);
    final loading = find.byType(LinearProgressIndicator);
    await tester.pumpWidget(_detail(api, item: _series));
    await tester.pump(const Duration(milliseconds: 299));
    expect(loading, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.widget<LinearProgressIndicator>(loading).value, isNull);
    final heading = find.text('剧集');
    final headingOrigin = tester.getTopLeft(heading);
    response.complete(api.episodes);
    await tester.pump(const Duration(milliseconds: 159));
    expect(loading, findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(loading, findsNothing);
    expect(tester.getTopLeft(heading), headingOrigin);
    expect(find.byKey(const ValueKey('mobile-detail-episode-s1e1')),
        findsOneWidget);
  });

  testWidgets('retry gets a fresh delay after a slow episode request fails',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    var response = Completer<List<JellyfinItem>>();
    final api = _EpisodeApi(loadEpisodes: () => response.future);
    addTearDown(api.dispose);
    final loading = find.byType(LinearProgressIndicator);
    await tester.pumpWidget(_detail(api, item: _series));
    await tester.pump(const Duration(milliseconds: 300));
    expect(loading, findsOneWidget);
    response.completeError(const JellyfinApiException('读取失败'));
    await tester.pump(const Duration(milliseconds: 160));
    expect(loading, findsNothing);
    expect(find.text('读取失败'), findsOneWidget);
    response = Completer<List<JellyfinItem>>();
    await tester.tap(find.text('重试'));
    await tester.pump(const Duration(milliseconds: 299));
    expect(loading, findsNothing);
    expect(find.text('重试'), findsNothing);
    response.complete(const []);
    await tester.pump();
    expect(find.text('没有可见的剧集。'), findsOneWidget);
    expect(loading, findsNothing);
  });

  testWidgets('closing details cancels the pending episode loading indicator',
      (tester) async {
    final response = Completer<List<JellyfinItem>>();
    final api = _EpisodeApi(loadEpisodes: () => response.future);
    addTearDown(api.dispose);
    await tester.pumpWidget(_detail(api, item: _series));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    response.complete(api.episodes);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing details releases the minimum loading display hold',
      (tester) async {
    final response = Completer<List<JellyfinItem>>();
    final api = _EpisodeApi(loadEpisodes: () => response.future);
    addTearDown(api.dispose);
    await tester.pumpWidget(_detail(api, item: _series));
    await tester.pump(const Duration(milliseconds: 300));
    response.complete(api.episodes);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('opens details at the top and leaves the season alone at $size',
        (tester) async {
      _viewport(tester, size);
      final api = _EpisodeApi();
      addTearDown(api.dispose);
      JellyfinItem? played;
      await tester.pumpWidget(_detail(api,
          item: _series,
          currentEpisodeId: 's2e34',
          play: (item) => played = item));
      await tester.pumpAndSettle();
      final scroll = find.byType(CustomScrollView);
      expect(
          Scrollable.of(tester.element(find.byKey(_cover))).position.pixels, 0);
      expect(find.text(_series.name).hitTestable(), findsOneWidget);
      final firstSeason = find.widgetWithText(ChoiceChip, '第 1 季');
      expect(tester.widget<ChoiceChip>(firstSeason).selected, isTrue);
      final current = find.byKey(const ValueKey('mobile-detail-episode-s2e34'));
      expect(current, findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '第 2 季'));
      await tester.pumpAndSettle();
      expect(current.hitTestable(), findsNothing);
      await tester.scrollUntilVisible(current, 300,
          scrollable: find
              .descendant(of: scroll, matching: find.byType(Scrollable))
              .first);
      expect(tester.widget<ListTile>(current).selected, isTrue);
      await tester.tap(current);
      await tester.pumpAndSettle();
      expect(played?.id, 's2e34');
    });
  }

  testWidgets('late artwork eases in without flashing the right detail card',
      (tester) async {
    _viewport(tester, const Size(800, 900));
    final api = _api();
    addTearDown(api.dispose);
    final backdrop = Completer<ImageInfo>();
    _cacheArtwork(
        api, api.backdropUrl(_movie.id, width: 1280), backdrop.future);
    final card = find
        .descendant(
            of: find.byKey(_tabletHeader),
            matching: find.byType(CinemaGlassPane))
        .first;
    await tester.pumpWidget(_detail(api, palette: CinemaGlassPalette.light));
    await tester.pumpAndSettle();
    final corner = tester.getTopLeft(card) + const Offset(20, 20);
    final before = await _pixel(tester, corner);
    const backdropAt = Offset(4, 4);
    int blue(int rgba) => (rgba >> 8) & 255;
    final unloaded = blue(await _pixel(tester, backdropAt));
    backdrop.complete(_artworkFrame(Colors.red));
    await tester.pump();
    await tester.pump();
    expect(blue(await _pixel(tester, backdropAt)), unloaded);
    await tester.pump(const Duration(milliseconds: 70));
    final halfway = blue(await _pixel(tester, backdropAt));
    expect(await _pixel(tester, corner), before);
    await tester.pumpAndSettle();
    final loaded = blue(await _pixel(tester, backdropAt));
    expect(halfway, inExclusiveRange(loaded, unloaded));
    expect(await _pixel(tester, corner), before);
    expect(before, 0xFFFFFFFF);
  });

  for (final (screen, paneWidth, roomy) in [
    (const Size(1280, 800), null, true),
    (const Size(768, 1024), null, true),
    (const Size(1280, 800), 360.0, false),
    (const Size(360, 800), null, false),
  ]) {
    testWidgets(
        'movie information, playback and overview reflow for $screen / $paneWidth',
        (tester) async {
      _viewport(tester, screen);
      final api = _api();
      addTearDown(api.dispose);
      JellyfinItem? played;
      await tester.pumpWidget(
          _detail(api, paneWidth: paneWidth, play: (item) => played = item));
      await tester.pumpAndSettle();
      expect(find.byKey(_tabletHeader), roomy ? findsOneWidget : findsNothing);
      final poster = tester.getRect(find.byKey(_cover));
      final title = tester.getRect(find.text(_movie.name));
      expect(poster.right, lessThan(title.left));
      final play = find.text('继续播放');
      final synopsis = find.text('剧情简介');
      final action = tester.getRect(play);
      if (roomy) {
        expect(action.left, greaterThan(poster.right));
        expect(action.bottom, lessThan(poster.bottom));
        expect(tester.getTopLeft(synopsis).dx, greaterThan(poster.right));
      } else {
        expect(action.top, greaterThan(poster.bottom));
      }
      expect(action.bottom, lessThan(tester.getTopLeft(synopsis).dy));
      expect(find.text('媒体规格'), findsOneWidget);
      expect(find.textContaining('120 分钟', findRichText: true), findsWidgets);
      expect(find.textContaining('8.4', findRichText: true), findsWidgets);
      expect(find.text('冒险'), findsOneWidget);
      expect(find.text('已观看 25%'), findsOneWidget);
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(played, _movie);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'backdrop follows the selected item, then fades into the page color',
      (tester) async {
    _viewport(tester, const Size(800, 900));
    final api = _api();
    addTearDown(api.dispose);
    _seedArtwork(api, api.backdropUrl(_movie.id, width: 1280), Colors.red);
    _seedArtwork(
        api, api.backdropUrl(_otherMovie.id, width: 1280), Colors.blue);
    await tester.pumpWidget(_detail(api, palette: CinemaGlassPalette.light));
    await tester.pumpAndSettle();
    final initial = await _pixel(tester, const Offset(4, 4));
    expect((initial >> 24) & 255, greaterThan((initial >> 8) & 255));
    expect(await _pixel(tester, const Offset(4, 700)), 0xF5F5F7FF);

    await tester.pumpWidget(
        _detail(api, item: _otherMovie, palette: CinemaGlassPalette.light));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-detail-backdrop-movie')),
        findsNothing);
    final current = await _pixel(tester, const Offset(4, 4));
    expect((current >> 8) & 255, greaterThan((current >> 24) & 255));
    expect(find.text('另一部电影'), findsOneWidget);
  });

  testWidgets(
      'missing backdrop falls back to the cover; high contrast uses the theme',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    final api = _api();
    addTearDown(api.dispose);
    // Flutter's test HTTP client rejects the uncached backdrop request.
    _seedArtwork(api, api.imageUrl(_movie.id, width: 720), Colors.red);
    await tester.pumpWidget(_detail(api));
    await tester.pumpAndSettle();
    final fallback = find.descendant(
      of: find.byType(CinemaMediaBackdrop),
      matching: find.byType(Image),
    );
    final urls = tester
        .widgetList<Image>(fallback)
        .map((image) => (image.image as NetworkImage).url);
    expect(urls, contains(api.imageUrl(_movie.id, width: 720).toString()));
    final color = await _pixel(tester, const Offset(4, 4));
    expect((color >> 24) & 255, greaterThan(0));

    await tester.pumpWidget(_detail(api, item: _otherMovie));
    await tester.pumpAndSettle();
    expect(await _pixel(tester, const Offset(4, 4)), 0x000000FF);

    await tester.pumpWidget(_detail(api, highContrast: true));
    await tester.pumpAndSettle();
    expect(find.byType(CinemaMediaBackdrop), findsNothing);
    expect(await _pixel(tester, const Offset(4, 4)), 0x000000FF);
    expect(tester.takeException(), isNull);
  });
}

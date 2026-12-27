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

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

void _seedArtwork(JellyfinApi api, Uri uri, Color color) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(24, 24);
  picture.dispose();
  final cache = PaintingBinding.instance.imageCache;
  final provider = NetworkImage(uri.toString(), headers: api.mediaHeaders);
  cache.putIfAbsent(
    provider,
    () => OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: image))),
  );
  addTearDown(() => cache.evict(provider));
}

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
                play: play ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );

void main() {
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

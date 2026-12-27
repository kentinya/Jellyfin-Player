// ignore: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_cinema_mobile/mobile_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_exit.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

const _movie = JellyfinItem(id: 'm', name: 'Movie sample', type: 'Movie');
const _resumedMovie = JellyfinItem(
  id: 'm',
  name: 'Movie sample',
  type: 'Movie',
  playbackPositionTicks: 300000000,
  runTimeTicks: 1800000000,
);
const _series = JellyfinItem(id: 's', name: 'Series sample', type: 'Series');
const _episode = JellyfinItem(
    id: 'e',
    name: 'Episode sample',
    type: 'Episode',
    seriesId: 's',
    seriesName: 'Series sample',
    parentIndexNumber: 1,
    indexNumber: 2);

class _Api extends JellyfinApi {
  _Api({this.secondMovieLibrary = false});

  final bool secondMovieLibrary;
  final videoParents = <String?>[];
  final recentParents = <String?>[];

  List<JellyfinItem> get featuredMovies => [_movie];

  @override
  Future<List<JellyfinItem>> fetchNextUp({
    String? seriesId,
    String? parentId,
    int limit = 24,
  }) async =>
      [];

  @override
  Future<List<JellyfinLibrary>> fetchLibraries() async => [
        const JellyfinLibrary(
            id: 'movies', name: '电影', collectionType: 'movies'),
        const JellyfinLibrary(
            id: 'shows', name: '电视剧', collectionType: 'tvshows'),
        if (secondMovieLibrary)
          const JellyfinLibrary(
              id: 'children', name: '儿童电影', collectionType: 'movies'),
      ];

  @override
  Future<SearchPage> fetchVideoLibraryPage({
    required VideoLibraryKind kind,
    String? parentId,
    VideoLibraryOrder order = VideoLibraryOrder.title,
    int startIndex = 0,
    int limit = 48,
    bool? played,
    String? genreId,
    bool count = true,
  }) async {
    (count ? videoParents : recentParents).add(parentId);
    final items =
        parentId == 'shows' ? (count ? [_series] : [_episode]) : featuredMovies;
    return SearchPage(items: items, total: items.length);
  }

  @override
  Future<List<JellyfinItem>> fetchResume(
          {int limit = 24, String? parentId}) async =>
      [_resumedMovie];

  @override
  Future<List<JellyfinItem>> fetchSeriesEpisodes(String seriesId) async =>
      [_episode];
}

class _SeriesHomeApi extends _Api {
  final metadataIds = <String>[];
  final episodeListIds = <String>[];

  @override
  Future<List<JellyfinItem>> fetchResume({int limit = 24, String? parentId}) async => [];

  @override
  Future<List<JellyfinItem>> fetchNextUp({
    String? seriesId,
    String? parentId,
    int limit = 24,
  }) async => [_episode];

  @override
  Future<JellyfinItem> fetchItem(String itemId) async {
    metadataIds.add(itemId);
    return const JellyfinItem(
        id: 's', name: 'Series sample', type: 'Series', overview: 'Show synopsis');
  }

  @override
  Future<List<JellyfinItem>> fetchSeriesEpisodes(String seriesId) async {
    episodeListIds.add(seriesId);
    return [
      _episode,
      const JellyfinItem(
        id: 's2e1',
        name: 'Season two premiere',
        type: 'Episode',
        parentIndexNumber: 2,
        indexNumber: 1,
      ),
    ];
  }
}

class _ResumeApi extends _Api {
  int reads = 0;
  bool synchronized = false;
  @override
  Future<List<JellyfinItem>> fetchResume(
      {int limit = 24, String? parentId}) async {
    reads++;
    return [
      JellyfinItem(
          id: 'm',
          name: 'Movie sample',
          type: 'Movie',
          runTimeTicks: const Duration(minutes: 12).inMicroseconds * 10,
          playbackPositionTicks:
              Duration(minutes: synchronized ? 5 : 2).inMicroseconds * 10),
    ];
  }
}

class _EmptyRefreshApi extends _Api {
  int libraries = 0;
  int resumes = 0;
  int recommendations = 0;
  final refreshedLibraries = Completer<List<JellyfinLibrary>>();

  @override
  Future<List<JellyfinLibrary>> fetchLibraries() async {
    if (++libraries == 1) return [];
    return refreshedLibraries.future;
  }

  @override
  Future<List<JellyfinItem>> fetchResume(
      {int limit = 24, String? parentId}) async {
    resumes++;
    return [];
  }

  @override
  Future<List<JellyfinItem>> fetchNextUp(
      {String? seriesId, String? parentId, int limit = 24}) async {
    recommendations++;
    return [];
  }
}

class _ApiWithFeatured extends _Api {
  @override
  List<JellyfinItem> get featuredMovies => const [
        _movie,
        JellyfinItem(id: 'm2', name: 'Another movie', type: 'Movie'),
      ];
}

class _Sessions implements SessionStore {
  @override
  Future<SavedSession?> load() async => const SavedSession(
      serverUrl: 'https://example.test/jf',
      userId: 'user',
      username: 'viewer',
      token: 'test-token');

  @override
  Future<void> save(SavedSession session) async {}

  @override
  Future<void> clear() async {}
}

Future<void> _pickLibrary(WidgetTester tester, String id) async {
  final vertical = find.byWidgetPredicate((widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down);
  await tester.scrollUntilVisible(find.text('我的媒体'), 180,
      scrollable: vertical.first);
  await tester.pumpAndSettle();
  final card = find.byKey(ValueKey('home-library-$id'));
  final horizontal = find.descendant(
      of: find.byKey(const PageStorageKey('cinema-library-shelf')),
      matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(card, 165, scrollable: horizontal);
  await tester.pumpAndSettle();
  await tester.tap(card);
  await tester.pumpAndSettle();
}

void main() {
  test('Android requires HTTPS and its baseline profile remains SDR', () {
    expect(mobileServer('https://example.test/jellyfin').path, '/jellyfin');
    expect(
        () => mobileServer('http://internal.test:8096'), throwsFormatException);
    expect(() => mobileServer('https://user:pw@example.test'),
        throwsFormatException);
    expect(mobileVideoProfile['TranscodingProfiles'], isEmpty);
  });

  testWidgets('video cache validates sizes, migrates, persists and restores defaults',
      (tester) async {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final values = <String, String>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (call.method == 'write') values[key] = args['value'] as String;
      if (call.method == 'read') return values[key];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MobileApp(api: _Api(), sessions: _Sessions()));
    await tester.pumpAndSettle();
    Future<void> cacheMenu() async {
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('视频缓存'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '视频缓存'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    }

    const key = 'mobile_video_high_bitrate_cache_v1';
    final field = find.byType(TextFormField);
    String size() => tester.widget<TextFormField>(field).controller!.text;
    await cacheMenu();
    expect(size(), isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(values, isEmpty);
    // Restart to read a previous version's toggle via the real preference path.
    values[key] = 'on';
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MobileApp(api: _Api(), sessions: _Sessions()));
    await tester.pumpAndSettle();
    await cacheMenu();
    expect(size(), '192');
    await tester.enterText(field, '1025');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入 1–1024 的整数'), findsOneWidget);
    expect(values[key], 'on');
    await tester.enterText(field, '256');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(values, {key: '256'});
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
    await tester.tap(find.text('视频输出设置'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '视频输出设置'), findsOneWidget);
    expect(find.widgetWithText(SwitchListTile, '开启画质处理'), findsOneWidget);
    expect(find.widgetWithText(SwitchListTile, 'SDR 转 HDR'), findsOneWidget);
    expect(
        tester
            .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, '匹配视频刷新率'))
            .value,
        isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级音频'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '高级音频'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '设置'), findsNothing);
    expect(find.byKey(const ValueKey('mobile-home-dock')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MobileApp(api: _Api(), sessions: _Sessions()));
    await tester.pumpAndSettle();
    await cacheMenu();
    expect(size(), '256');
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(values, {key: 'off'});
  });

  testWidgets('an empty home refreshes by dragging and waits for the request',
      (tester) async {
    final api = _EmptyRefreshApi();
    await tester.pumpWidget(MobileApp(api: api, sessions: _Sessions()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新'), findsNothing);
    expect(find.text('还没有可展示的影片'), findsOneWidget);
    final home = find.byKey(const PageStorageKey('mobile-cinema-home'));
    await tester.dragFrom(
        tester.getTopLeft(home) + const Offset(180, 100), const Offset(0, 340));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.libraries, 2);
    expect(api.resumes, 2);
    expect(api.recommendations, 2);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    api.refreshedLibraries.complete([]);
    await tester.pumpAndSettle();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('phone uses touch navigation and opens playback route',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(
        api: _Api(),
        sessions: _Sessions(),
        playbackBuilder: (_, item) =>
            Scaffold(body: Text('Playing ${item.id}'))));
    await tester.pumpAndSettle();
    final dock = find.byKey(const ValueKey('mobile-cinema-dock-phone'));
    expect(dock, findsOneWidget);
    expect(find.text('记录'), findsNothing);
    expect(find.descendant(of: dock, matching: find.byType(InkWell)),
        findsNWidgets(4));
    final resume = find.byKey(const ValueKey('mobile-item-m')).first;
    await tester.ensureVisible(resume);
    await tester.tap(resume);
    await tester.pumpAndSettle();
    expect(find.text('Playing m'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('normal preview has one play entry and does not show the HDR lab',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MobileApp(
      api: _Api(),
      sessions: _Sessions(),
      playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
    ));
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'movies');
    await tester.tap(find.byKey(const ValueKey('mobile-item-m')).first);
    await tester.pumpAndSettle();
    expect(find.text('HDR10 试播'), findsNothing);
    final play = find.text('播放');
    expect(play, findsOneWidget);
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(find.text('Playing m'), findsOneWidget);
  });

  testWidgets('home collection card goes to the exact library', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _Api(secondMovieLibrary: true);
    await tester.pumpWidget(MobileApp(api: api, sessions: _Sessions()));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('home-library-movies'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(api.videoParents, ['movies']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home banner is manual, supports compact phones and can play',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _ApiWithFeatured();
    await tester.pumpWidget(MobileApp(
      api: api,
      sessions: _Sessions(),
      playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
    ));
    await tester.pumpAndSettle();
    final pages = find.byKey(const ValueKey('featured-carousel'));
    double? page() => tester.widget<PageView>(pages).controller!.page;
    expect(page(), 0);
    expect(tester.getSize(pages), const Size(320, 400));
    await tester.pump(const Duration(seconds: 8));
    expect(page(), 0);
    await tester.dragFrom(
      tester.getTopLeft(pages) + const Offset(270, 85),
      const Offset(-230, 0),
    );
    await tester.pumpAndSettle();
    expect(page(), 1);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    int movieRequests() =>
        api.recentParents.where((id) => id == 'movies').length;
    expect(movieRequests(), 1);
    await tester.dragFrom(
      tester.getTopLeft(pages) + const Offset(150, 100),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(movieRequests(), 2);
    expect(page(), 1);
    await tester.tap(find.byKey(const ValueKey('featured-play')));
    await tester.pumpAndSettle();
    expect(find.text('Playing m2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final slow in [false, true]) {
    testWidgets(
        'return from playback reads the saved position (${slow ? 'slow stop' : 'prompt stop'})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _ResumeApi();
      final save = Completer<void>();
      int finalReports = 0;
      await tester.pumpWidget(MobileApp(
        api: api,
        sessions: _Sessions(),
        playbackBuilder: (_, item) => MobilePlaybackExit(
          finish: () async {
            finalReports++;
            await save.future;
            api.synchronized = true;
          },
          child: Scaffold(appBar: AppBar(title: const Text('Playing'))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('剩 10 分钟'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mobile-item-m')).first);
      await tester.pumpAndSettle();
      if (slow) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byType(BackButton));
      }
      await tester.pump();
      expect(finalReports, 1);
      expect(find.text('Playing'), findsOneWidget);
      expect(api.reads, 1);
      if (slow) {
        // A second Back must not add another stop. A slow network does not
        // keep the player route open past the grace period.
        await tester.binding.handlePopRoute();
        await tester.pump(MobilePlaybackExit.gracePeriod);
        await tester.pumpAndSettle();
        expect(find.text('Playing'), findsNothing);
        expect(find.text('剩 10 分钟'), findsOneWidget);
        expect(finalReports, 1);
        expect(api.reads, 1);
      }
      save.complete();
      await tester.pumpAndSettle();
      expect(find.text('Playing'), findsNothing);
      expect(find.text('剩 7 分钟'), findsOneWidget);
      expect(api.reads, 2);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tablet home stays full width in portrait and landscape',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1024);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(
      api: _ApiWithFeatured(),
      sessions: _Sessions(),
    ));
    await tester.pumpAndSettle();
    final dock = find.byKey(const ValueKey('mobile-cinema-dock-tablet'));
    final pages = find.byKey(const ValueKey('featured-carousel'));
    expect(dock, findsOneWidget);
    expect(tester.getSize(pages), const Size(800, 392));
    await tester.dragFrom(
      tester.getTopLeft(pages) + const Offset(660, 120),
      const Offset(-510, 0),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<PageView>(pages).controller!.page, 1);
    tester.view.physicalSize = const Size(1024, 800);
    await tester.pumpAndSettle();
    final landscape = tester.getSize(pages);
    expect(landscape.width, 1024);
    expect(landscape.height, closeTo(501.76, 0.01));
    expect(tester.widget<PageView>(pages).controller!.page, 1);
    expect(dock, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (screen, tablet) in [
    (const Size(390, 844), false),
    (const Size(800, 1024), true),
    (const Size(1280, 800), true),
  ]) {
    testWidgets('home series opens the show and keeps explicit quick play at $screen',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _SeriesHomeApi();
      await tester.pumpWidget(MobileApp(
        api: api,
        sessions: _Sessions(),
        playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
      ));
      await tester.pumpAndSettle();

      // The hero takes you to the series, not the episode it advertises.
      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Series sample'), findsOneWidget);
      expect(find.text('Show synopsis'), findsOneWidget);
      expect(api.metadataIds, ['s']);
      expect(api.episodeListIds, ['s']);
      expect(find.byKey(const ValueKey('mobile-tablet-detail-header')),
          tablet ? findsOneWidget : findsNothing);
      final seasonTwo = find.widgetWithText(ChoiceChip, '第 2 季');
      await tester.ensureVisible(seasonTwo);
      await tester.tap(seasonTwo);
      await tester.pumpAndSettle();
      expect(find.text('Episode sample'), findsNothing);
      final premiere = find.text('Season two premiere');
      await tester.ensureVisible(premiere);
      await tester.tap(premiere);
      await tester.pumpAndSettle();
      expect(find.text('Playing s2e1'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('mobile-item-e')).first;
      await tester.ensureVisible(card);
      await tester.tap(find.descendant(of: card, matching: find.text('Series sample')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Series sample'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      final quickPlay = find.byTooltip('播放此集');
      await tester.ensureVisible(quickPlay);
      await tester.tap(quickPlay);
      await tester.pumpAndSettle();
      expect(find.text('Playing e'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tablet keeps the catalog and series detail visible together',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(
      api: _Api(),
      sessions: _Sessions(),
      playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-cinema-dock-tablet')),
        findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('记录'), findsNothing);
    await _pickLibrary(tester, 'shows');
    await tester.tap(find.byKey(const ValueKey('mobile-item-s')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-item-s')), findsOneWidget);
    expect(find.text('Episode sample'), findsOneWidget);
    await tester.tap(find.text('Episode sample'));
    await tester.pumpAndSettle();
    expect(find.text('Playing e'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

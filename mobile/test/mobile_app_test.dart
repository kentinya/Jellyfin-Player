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
  await tester.tap(find.byKey(const ValueKey('mobile-library-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('mobile-library-more-$id')));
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

  testWidgets('video cache menu defaults off and persists separately',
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

    bool selected(String title) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, title)).selected;
    await cacheMenu();
    expect(selected('默认缓存'), isTrue);
    await tester.tap(find.text('高码率缓存'));
    await tester.pumpAndSettle();
    expect(values, {'mobile_video_high_bitrate_cache_v1': 'on'});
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
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-home-dock')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MobileApp(api: _Api(), sessions: _Sessions()));
    await tester.pumpAndSettle();
    await cacheMenu();
    expect(selected('高码率缓存'), isTrue);
    await tester.tap(find.text('默认缓存'));
    await tester.pumpAndSettle();
    expect(values, {'mobile_video_high_bitrate_cache_v1': 'off'});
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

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
    videoParents.add(parentId);
    return SearchPage(
        items: parentId == 'shows' ? [_series] : [_movie], total: 1);
  }

  @override
  Future<List<JellyfinItem>> fetchResume({int limit = 24}) async => [_movie];

  @override
  Future<List<JellyfinItem>> fetchItems({
    String types = 'Movie,Series,MusicAlbum',
    int limit = 60,
    String? search,
    String? parentId,
  }) async =>
      types == 'Series' ? [_series] : [_movie];

  @override
  Future<List<JellyfinItem>> fetchSeriesEpisodes(String seriesId) async =>
      [_episode];
}

class _ResumeApi extends _Api {
  int reads = 0;
  bool synchronized = false;
  @override
  Future<List<JellyfinItem>> fetchResume({int limit = 24}) async {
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

class _ApiWithFeatured extends _Api {
  @override
  Future<List<JellyfinItem>> fetchItems({
    String types = 'Movie,Series,MusicAlbum',
    int limit = 60,
    String? search,
    String? parentId,
  }) async =>
      const [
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

void main() {
  test('Android preview requires HTTPS and does not advertise HDR', () {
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
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('视频缓存'));
      await tester.pumpAndSettle();
    }

    bool selected(String title) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, title)).selected;
    await cacheMenu();
    expect(selected('默认缓存'), isTrue);
    await tester.tap(find.text('高码率缓存'));
    await tester.pumpAndSettle();
    expect(values, {'mobile_video_high_bitrate_cache_v1': 'on'});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MobileApp(api: _Api(), sessions: _Sessions()));
    await tester.pumpAndSettle();
    await cacheMenu();
    expect(selected('高码率缓存'), isTrue);
    await tester.tap(find.text('默认缓存'));
    await tester.pumpAndSettle();
    expect(values, {'mobile_video_high_bitrate_cache_v1': 'off'});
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
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    await tester.tap(find.byKey(const ValueKey('mobile-item-m')));
    await tester.pumpAndSettle();
    expect(find.text('Playing m'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HDR10 trial is a separate action with an explicit cancel',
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
    await tester.tap(find.text('电影').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-item-m')).first);
    await tester.pumpAndSettle();
    final trial = find.text('HDR10 试播');
    expect(trial, findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    await tester.ensureVisible(trial);
    await tester.tap(trial);
    await tester.pumpAndSettle();
    expect(find.text('HDR10 原片试播'), findsOneWidget);
    expect(find.text('开始试播'), findsOneWidget);
    expect(find.text('原生显示试播'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('HDR10 原片试播'), findsNothing);
    expect(find.text('Playing m'), findsNothing);
    expect(trial, findsOneWidget);
  });

  for (final multiple in [false, true]) {
    testWidgets('home movie shortcut honors actual library scope ($multiple)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Api(secondMovieLibrary: multiple);
      await tester.pumpWidget(MobileApp(api: api, sessions: _Sessions()));
      await tester.pumpAndSettle();

      final action = find.text(multiple ? '选择电影库' : '查看全部');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      if (multiple) {
        expect(api.videoParents, isEmpty);
        expect(find.byKey(const ValueKey('mobile-library-more-movies')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('mobile-library-more-shows')),
            findsNothing);
        await tester
            .tap(find.byKey(const ValueKey('mobile-library-more-children')));
        await tester.pumpAndSettle();
      }
      expect(api.videoParents.toSet(), {multiple ? 'children' : 'movies'});
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('home banner is manual, supports compact phones and can play',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(
      api: _ApiWithFeatured(),
      sessions: _Sessions(),
      playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('下一张'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-hero-play')));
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
      await tester.tap(find.byKey(const ValueKey('mobile-item-m')));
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
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.text('电视剧'));
    await tester.pumpAndSettle();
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

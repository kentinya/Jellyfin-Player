import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/home_featured_banner.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/screen_library_data.dart';
import 'package:jellyfin_universal_player/screen_library_view.dart';

const libraries = [
  JellyfinLibrary(id: 'movies-1', name: '4K 电影', collectionType: 'movies'),
  JellyfinLibrary(id: 'shows-1', name: '日剧', collectionType: 'tvshows'),
];

const older = {
  'Id': 'older',
  'Name': 'Older entry',
  'Type': 'Movie',
  'ProductionYear': 2002,
  'UserData': {'Played': true},
};
const newer = {
  'Id': 'newer',
  'Name': 'Newer entry',
  'Type': 'Movie',
  'ProductionYear': 2024,
};
const show = {'Id': 'series', 'Name': 'Show title', 'Type': 'Series'};
const resume = JellyfinItem(
  id: 'e1',
  name: 'First episode',
  type: 'Episode',
  seriesId: 'series',
  seriesName: 'Show title',
  parentIndexNumber: 1,
  indexNumber: 1,
  playbackPositionTicks: 4200000000,
  runTimeTicks: 15000000000,
);
const duplicate = JellyfinItem(
  id: 'e2',
  name: 'Later episode',
  type: 'Episode',
  seriesId: 'series',
  seriesName: 'Show title',
  parentIndexNumber: 1,
  indexNumber: 2,
);
const next = JellyfinItem(
  id: 'e3',
  name: 'Next episode',
  type: 'Episode',
  seriesId: 'different',
  seriesName: 'Second show',
  parentIndexNumber: 2,
  indexNumber: 3,
);

http.Response page(List<Map<String, Object?>> data, [int? total]) =>
    http.Response(
      jsonEncode({'Items': data, 'TotalRecordCount': total ?? data.length}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  late JellyfinApi api;
  late List<http.Request> requests;
  late Future<http.Response> Function(http.Request) respond;
  setUp(() {
    requests = [];
    respond = (r) async {
      final q = r.url.queryParameters;
      if (r.url.path.endsWith('/Genres')) {
        return page([
          {'Id': 'sci-fi', 'Name': '科幻', 'Type': 'Genre'},
        ]);
      }
      if (r.url.path.endsWith('/Resume')) {
        return page([
          {
            'Id': 'e1',
            'Name': 'First episode',
            'Type': 'Episode',
            'SeriesName': 'Show title',
            'SeriesId': 'series',
            'ParentIndexNumber': 1,
            'IndexNumber': 1,
            'RunTimeTicks': 15000000000,
            'UserData': {'PlaybackPositionTicks': 4200000000},
          },
        ]);
      }
      if (r.url.path.endsWith('/NextUp')) return page([]);
      if (q['IncludeItemTypes'] == 'Episode') {
        Map<String, Object?> episode(String id, String seriesId, int number) =>
            {
              'Id': id,
              'SeriesId': seriesId,
              'SeriesName': 'Series $seriesId',
              'Type': 'Episode',
              'IndexNumber': number,
              'ParentIndexNumber': 1,
            };
        return page([
          episode('recent', 'A', 8),
          episode('repeated', 'A', 7),
          episode('different', 'B', 2),
        ]);
      }
      if (q['IncludeItemTypes'] == 'Series') return page([show]);
      if (q['IsPlayed'] == 'false' || q['GenreIds'] == 'sci-fi') {
        return page([newer]);
      }
      if (q['SortBy'] == 'ProductionYear,SortName') return page([newer, older]);
      return page([older, newer]);
    };
    api = JellyfinApi(
      deviceId: 'test',
      client: MockClient((r) {
        requests.add(r);
        return respond(r);
      }),
    )..restoreSession(
        serverUrl: 'https://example.test/jellyfin',
        savedToken: 'test-token',
        savedUserId: 'user',
        savedUsername: 'test',
      );
  });
  tearDown(() => api.dispose());

  Widget screen(
    int tab, {
    List<JellyfinLibrary> videoLibraries = libraries,
    List<JellyfinItem> resumed = const [resume],
    List<JellyfinItem> upNext = const [duplicate, next],
    ValueChanged<JellyfinItem>? onOpen,
    ValueChanged<JellyfinItem>? onPlay,
    ValueChanged<String>? onNavigate,
  }) =>
      MaterialApp(
        home: Scaffold(
          body: ScreenLibraryView(
            libraries: videoLibraries,
            selectedLibrary: tab == 0 ? null : videoLibraries[tab - 1],
            api: api,
            refreshRevision: 0,
            resume: resumed,
            upNext: upNext,
            onOpen: onOpen ?? (_) {},
            onPlay: onPlay ?? (_) {},
            onNavigate: onNavigate ?? (_) {},
          ),
        ),
      );

  test(
    'series watch prioritizes a resume and displays real remaining time',
    () {
      expect(buildSeriesWatchShelf([resume, duplicate], [duplicate, next]), [
        resume,
        next,
      ]);
      expect(episodeShelfDetail(resume), '第 1 季 · 第 1 集 · 剩 18 分钟');
      expect(episodeShelfDetail(next), '第 2 季 · 第 3 集');
      expect(groupRecentEpisodes([duplicate, resume, next]), [duplicate, next]);
      final home =
          buildHomeWatchShelves([resume, duplicate], [duplicate, next]);
      expect(home.resume, [resume]);
      expect(home.next, [next]);
    },
  );

  testWidgets(
    'home uses server DateCreated and groups recent episodes separately',
    (tester) async {
      JellyfinItem? played;
      String? tab;
      await tester.pumpWidget(
        screen(0, onPlay: (item) => played = item, onNavigate: (i) => tab = i),
      );
      await tester.pumpAndSettle();
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.byTooltip('继续播放 Show title'), findsOneWidget);
      await tester.tap(find.byTooltip('继续播放 Show title'));
      expect(played, resume);
      expect(
        requests.map((r) => r.url.queryParameters['IncludeItemTypes']),
        unorderedEquals(['Movie', 'Episode']),
      );
      expect(
        requests.every(
          (r) =>
              r.url.queryParameters['SortBy'] == 'DateCreated,SortName' &&
              r.url.queryParameters['SortOrder'] == 'Descending,Ascending' &&
              r.url.path == '/jellyfin/Users/user/Items',
        ),
        isTrue,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('desktop-shelf-title-4K 电影')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final movies = find.descendant(
        of: find.byKey(const ValueKey('desktop-shelf-title-4K 电影')),
        matching: find.text('查看全部'),
      );
      await tester.ensureVisible(movies);
      await tester.pumpAndSettle();
      await tester.tap(movies);
      expect(tab, 'movies-1');
      await tester.scrollUntilVisible(
        find.text('Series A'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Series A'), findsOneWidget);
      expect(find.text('新入库 · 第 1 季 · 第 8 集'), findsOneWidget);
      expect(find.text('新入库 · 第 1 季 · 第 7 集'), findsNothing);
    },
  );

  testWidgets(
    'loading a home shelf keeps the following shelf in place',
    (tester) async {
      final movies = Completer<http.Response>();
      final defaultResponse = respond;
      respond = (request) =>
          request.url.queryParameters['ParentId'] == libraries.first.id
              ? movies.future
              : defaultResponse(request);
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(screen(0));
      await tester.pumpAndSettle();

      final shows = find.byKey(const ValueKey('desktop-shelf-title-日剧'));
      expect(shows, findsOneWidget);
      final before = tester.getTopLeft(shows);
      movies.complete(page([older, newer]));
      await tester.pumpAndSettle();
      expect(find.text('Newer entry'), findsWidgets);
      expect(tester.getTopLeft(shows), before);
    },
  );

  testWidgets(
    'fast home scrolling stops at the viewport edges on the first frame',
    (tester) async {
      await tester.pumpWidget(
        screen(0, videoLibraries: [
          libraries.first,
          for (var i = 0; i < 9; i++)
            JellyfinLibrary(
                id: 'shows-$i', name: 'Series $i', collectionType: 'tvshows'),
        ]),
      );
      await tester.pumpAndSettle();

      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      Future<void> wheel(double delta) => tester.sendEventToBinding(
            PointerScrollEvent(
              position: const Offset(400, 300),
              scrollDelta: Offset(0, delta),
            ),
          );

      await wheel(10000);
      await tester.pump();
      expect(position.pixels, closeTo(position.maxScrollExtent, .01));
      final bottom = position.pixels;
      await tester.pumpAndSettle();
      expect(position.pixels, bottom);

      await wheel(-10000);
      await tester.pump();
      expect(position.pixels, position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(position.pixels, position.minScrollExtent);
    },
  );

  testWidgets(
    'home wheel ticks interpolate and reverse immediately',
    (tester) async {
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpWidget(screen(0));
      await tester.pumpAndSettle();

      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      Future<void> wheel(double delta) => tester.sendEventToBinding(
            PointerScrollEvent(
              position: const Offset(400, 300),
              scrollDelta: Offset(0, delta),
            ),
          );
      Future<void> tick() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
      }

      await wheel(80);
      await tick();
      expect(position.pixels, inExclusiveRange(0, 80));
      await wheel(80);
      await tester.pumpAndSettle();
      expect(position.pixels, 160);

      await wheel(80);
      await tick();
      final reversalPoint = position.pixels;
      await wheel(-80);
      await tick();
      expect(position.pixels, lessThan(reversalPoint));
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(reversalPoint - 80, .01));

      final beforePrecise = position.pixels;
      await wheel(4);
      expect(position.pixels, closeTo(beforePrecise + 4, .01));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pumpAndSettle();
      final beforeReducedMotion = position.pixels;
      await wheel(80);
      expect(position.pixels, closeTo(beforeReducedMotion + 80, .01));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'featured carousel keeps the real resume and changes only on demand',
    (tester) async {
      JellyfinItem? played;
      JellyfinItem? opened;
      await tester.pumpWidget(
        screen(
          0,
          onPlay: (item) => played = item,
          onOpen: (item) => opened = item,
        ),
      );
      await tester.pumpAndSettle();

      final banner = find.byType(HomeFeaturedBanner);
      expect(banner, findsOneWidget);
      await tester.tap(
        find.descendant(of: banner, matching: find.text('继续播放')),
      );
      expect(played, resume);
      await tester.pump(const Duration(seconds: 10));
      final pages = find.byKey(const ValueKey('featured-carousel'));
      double? page() => tester.widget<PageView>(pages).controller!.page;
      expect(page(), 0);
      await tester.dragFrom(
        tester.getTopLeft(pages) + const Offset(600, 90),
        const Offset(-560, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(page(), 1);
      await tester.tap(
        find.descendant(of: banner, matching: find.text('查看详情')),
      );
      expect(opened?.id, 'older');
      await tester.tap(find.byTooltip('上一张海报'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: banner, matching: find.text('继续播放')),
        findsOneWidget,
      );
    },
  );

  testWidgets('movie filters and sorting reach the server together', (
    tester,
  ) async {
    await tester.pumpWidget(screen(1));
    await tester.pumpAndSettle();
    expect(find.text('Show title'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '未看'));
    await tester.pumpAndSettle();
    expect(find.text('Older entry'), findsNothing);
    await tester.tap(find.byTooltip('电影类型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('科幻'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('电影排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发行年份'));
    await tester.pumpAndSettle();
    final q = requests.last.url.queryParameters;
    expect(q['ParentId'], 'movies-1');
    expect(q['IsPlayed'], 'false');
    expect(q['GenreIds'], 'sci-fi');
    expect(q['SortBy'], 'ProductionYear,SortName');
    expect(q['StartIndex'], '0');
    expect(find.text('Newer entry'), findsOneWidget);
  });

  testWidgets('catalog pages use the server offset without repeating cards', (
    tester,
  ) async {
    respond = (r) async {
      if (r.url.path.endsWith('/Genres')) return page([]);
      return r.url.queryParameters['StartIndex'] == '0'
          ? page([older], 2)
          : page([newer], 2);
    };
    await tester.pumpWidget(screen(1));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('加载更多'));
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(requests.last.url.queryParameters['StartIndex'], '1');
    expect(find.text('Older entry'), findsOneWidget);
    expect(find.text('Newer entry'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
  });

  testWidgets('switching tabs ignores older in-flight catalog responses', (
    tester,
  ) async {
    final movies = Completer<http.Response>();
    final original = respond;
    respond = (r) async {
      if (r.url.path.endsWith('/Genres')) return page([]);
      if (r.url.path.endsWith('/Resume') || r.url.path.endsWith('/NextUp')) {
        return original(r);
      }
      if (r.url.queryParameters['IncludeItemTypes'] == 'Movie') {
        return movies.future;
      }
      return page([show]);
    };
    JellyfinItem? opened;
    await tester.pumpWidget(screen(1));
    await tester.pump();
    await tester.pumpWidget(screen(2, onOpen: (i) => opened = i));
    await tester.pumpAndSettle();
    movies.complete(page([older]));
    await tester.pumpAndSettle();
    expect(find.text('Older entry'), findsNothing);
    expect(find.text('第 1 季 · 第 1 集 · 剩 18 分钟'), findsOneWidget);
    final card = find.byKey(const ValueKey('series'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    expect(opened?.id, 'series');
  });

  testWidgets('recent shelf failure does not block the other shelf', (
    tester,
  ) async {
    final original = respond;
    respond = (r) => r.url.queryParameters['IncludeItemTypes'] == 'Movie'
        ? Future.value(http.Response('', 400))
        : original(r);
    await tester.pumpWidget(screen(0, resumed: [], upNext: []));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('加载失败，重试'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('desktop-shelf-title-日剧')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  });
}

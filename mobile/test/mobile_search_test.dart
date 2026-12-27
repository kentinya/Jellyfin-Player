import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

class _Session implements SessionStore {
  @override
  Future<SavedSession?> load() async => const SavedSession(
        serverUrl: 'https://example.test/jf',
        userId: 'viewer',
        username: 'viewer',
        token: 'test-token',
      );
  @override
  Future<void> save(SavedSession session) async {}
  @override
  Future<void> clear() async {}
}

http.Response page(String? id, String name, int total,
        {String type = 'Movie', String? overview}) =>
    http.Response(
      jsonEncode({
        'Items': [
          if (id != null)
            {
              'Id': id,
              'Name': name,
              'Type': type,
              if (overview != null) 'Overview': overview,
            },
        ],
        'TotalRecordCount': total,
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> openSearch(
    WidgetTester tester, Size size, MockClient client) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MobileApp(
    api: JellyfinApi(client: client),
    sessions: _Session(),
    playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('搜索'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('main tabs keep one dock, slide its selection and retain search',
      (tester) async {
    var queries = 0;
    final client = MockClient((request) async {
      if (request.url.queryParameters['SearchTerm'] == '电影') {
        queries++;
        return page('one', '结果一', 1);
      }
      return page(null, '', 0);
    });
    tester.view.padding = const FakeViewPadding(bottom: 26);
    tester.view.viewPadding = const FakeViewPadding(bottom: 26);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await openSearch(tester, const Size(390, 844), client);

    final dock = find.byType(CinemaDock);
    final dockElement = tester.element(dock);
    final dockBounds = tester.getRect(dock);
    final glass =
        find.descendant(of: dock, matching: find.byType(CinemaGlassPane));
    expect(dockBounds.bottom - tester.getRect(glass).bottom, 38);
    final pill = find.descendant(
      of: find.byKey(const ValueKey('cinema-dock-highlight')),
      matching: find.byType(DecoratedBox),
    );
    final searchPillX = tester.getCenter(pill).dx;
    final input = find.byType(EditableText);
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.byType(BackButton), findsNothing);
    expect(Navigator.of(tester.element(dock)).canPop(), isFalse);
    await tester.enterText(input, '电影');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('结果一'), findsOneWidget);

    Animation<double> tabFade(String tab) => tester
        .widget<FadeTransition>(find.byKey(ValueKey('mobile-tab-enter-$tab')))
        .opacity;
    await tester.tap(find.byKey(const ValueKey('mobile-library-more')));
    await tester.pump();
    final libraryFade = tabFade('libraries');
    expect(libraryFade.value, lessThan(1));
    expect(find.widgetWithText(AppBar, '资源库'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(tester.element(dock), same(dockElement));
    expect(tester.getRect(dock), dockBounds);
    expect(tester.getCenter(pill).dx, closeTo(searchPillX, .01));
    await tester.pump(const Duration(milliseconds: 90));
    final midway = tester.getCenter(pill).dx;
    expect(midway, lessThan(searchPillX));
    await tester.pumpAndSettle();
    expect(tester.getCenter(pill).dx, lessThan(midway));
    expect(libraryFade.value, 1);

    final home = find.byKey(const ValueKey('mobile-home-enter'));
    await tester.tap(find.byKey(const ValueKey('mobile-home-dock')));
    await tester.pump();
    final fade = tester.widget<FadeTransition>(home).opacity;
    expect(fade.value, lessThan(.60));
    await tester.pump(const Duration(milliseconds: 80));
    expect(fade.value, inExclusiveRange(.60, 1));
    await tester.pumpAndSettle();
    expect(fade.value, 1);
    expect(tester.getRect(dock), dockBounds);
    expect(tester.element(dock), same(dockElement));

    await tester.tap(find.byTooltip('设置'));
    await tester.pump();
    expect(tabFade('settings').value, lessThan(1));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
    expect(tester.element(dock), same(dockElement));
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(tester.widget<CinemaDock>(dock).selected, CinemaTab.home);

    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    expect(tabFade('search').value, lessThan(1));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).controller.text, '电影');
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);
    expect(find.text('结果一'), findsOneWidget);
    expect(queries, 1);
  });

  testWidgets('phone searches the server, pages and starts the chosen title',
      (tester) async {
    final offsets = <String?>[];
    final client = MockClient((request) async {
      final q = request.url.queryParameters;
      if (!q.containsKey('SearchTerm')) return page(null, '', 0);
      expect(request.url.path, '/jf/Users/viewer/Items');
      expect(q['SearchTerm'], '电影');
      expect(q['IncludeItemTypes'], 'Movie,Series,Episode,Video');
      offsets.add(q['StartIndex']);
      return q['StartIndex'] == '0' ? page('a', '结果一', 2) : page('b', '结果二', 2);
    });
    await openSearch(tester, const Size(390, 844), client);
    await tester.enterText(find.byType(TextField), '  电影  ');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(offsets, ['0', '1']);
    expect(find.text('结果一'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-item-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(find.text('Playing b'), findsOneWidget);
  });

  testWidgets('tablet keeps results beside details and ignores late queries',
      (tester) async {
    final late = Completer<http.Response>();
    final client = MockClient((request) async {
      final q = request.url.queryParameters['SearchTerm'];
      return switch (q) {
        'old' => await late.future,
        'new' => page('n', '新的结果', 1),
        _ => page(null, '', 0),
      };
    });
    await openSearch(tester, const Size(1024, 640), client);
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    late.complete(page('old', '过期结果', 1));
    await tester.pumpAndSettle();
    expect(find.text('过期结果'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('search-item-n')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-item-n')), findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('新的结果'), findsNothing);
  });

  for (final (size, slideKey) in [
    (const Size(390, 844), 'mobile-detail-route-slide'),
    (const Size(1024, 640), 'mobile-inline-detail-slide'),
  ]) {
    testWidgets('search series slides in with its episodes at $size',
        (tester) async {
      final episodes = Completer<http.Response>();
      var episodeRequests = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/Shows/s/Episodes')) {
          episodeRequests++;
          return episodes.future;
        }
        return request.url.queryParameters['SearchTerm'] == '剧'
            ? page('s', '搜索剧集', 1, type: 'Series', overview: '搜索剧集简介')
            : page(null, '', 0);
      });
      await openSearch(tester, size, client);
      await tester.enterText(find.byType(TextField), '剧');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-item-s')));
      await tester.pump(const Duration(milliseconds: 200));
      final slide = find.byKey(ValueKey(slideKey));
      expect(slide, findsNothing);
      expect(episodeRequests, 1);
      episodes.complete(page('e', '搜索单集', 1, type: 'Episode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.widget<SlideTransition>(slide).position.value.dx,
          inExclusiveRange(0, .06));
      expect(find.text('搜索剧集简介'), findsOneWidget);
      expect(find.text('搜索单集'), findsOneWidget);
      expect(episodeRequests, 1);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('leaving the search tab cancels the pending series opening',
      (tester) async {
    final episodes = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/Shows/s/Episodes')) return episodes.future;
      return request.url.queryParameters['SearchTerm'] == '剧'
          ? page('s', '搜索剧集', 1, type: 'Series')
          : page(null, '', 0);
    });
    await openSearch(tester, const Size(390, 844), client);
    await tester.enterText(find.byType(TextField), '剧');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-item-s')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('mobile-home-dock')));
    await tester.pumpAndSettle();
    episodes.complete(page('e', '搜索单集', 1, type: 'Episode'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-detail-route-slide')), findsNothing);
    expect(find.text('搜索单集'), findsNothing);
  });
}

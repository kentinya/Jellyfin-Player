import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
// Keep the existing Flutter Material import for SDK compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/library_page.dart';
import 'package:jellyfin_universal_player/music_library_view.dart';
import 'package:jellyfin_universal_player/playback_preferences.dart';
import 'package:jellyfin_universal_player/session_store.dart';

class _SavedLogin implements SessionStore {
  @override
  Future<SavedSession?> load() async => const SavedSession(
        serverUrl: 'https://example.org/jellyfin',
        userId: 'user-id',
        username: 'test',
        token: 'token',
      );

  @override
  Future<void> clear() async {}

  @override
  Future<void> save(SavedSession session) async {}
}

http.Response _page(List<Map<String, Object?>> items, int total) =>
    http.Response(
      jsonEncode({'Items': items, 'TotalRecordCount': total}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, String> _item(String id, String name, String type) => {
      'Id': id,
      'Name': name,
      'Type': type,
    };

Map<String, String> _library(String id, String name, String type) => {
      ..._item(id, name, 'CollectionFolder'),
      'CollectionType': type,
    };

http.Response _views() => _page([
      _library('cinema4k', '4K 影院', 'movies'),
      _library('kids', '儿童电影', 'movies'),
      _library('jdrama', '日剧库', 'tvshows'),
      _library('flac', '无损收藏', 'music'),
    ], 4);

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
  testWidgets('trackpad pull refreshes even an empty desktop home',
      (tester) async {
    var views = 0;
    var resumeReads = 0;
    final pending = Completer<http.Response>();
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('/UserViews') && ++views == 2) {
        return pending.future;
      }
      if (request.url.path.endsWith('/Resume')) resumeReads++;
      return _page([], 0);
    }));
    await tester.pumpWidget(MaterialApp(
      home: LibraryPage(
        api: api,
        sessionStore: _SavedLogin(),
        openMediaDetails: (_, __) => const SizedBox.shrink(),
        openVideo: (_, __) => const SizedBox.shrink(),
        playMusic: (_, __, ___) {},
        stopMusic: () async {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('当前账号没有可见的媒体库'), findsOneWidget);

    final home = find.byKey(const PageStorageKey('screen-home'));
    final start = tester.getCenter(home);
    final gesture =
        await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await gesture.panZoomStart(start);
    await gesture.panZoomUpdate(start, pan: const Offset(0, 20));
    await gesture.panZoomUpdate(start, pan: const Offset(0, 300));
    await gesture.panZoomEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(views, 2);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);

    pending.complete(_page([], 0));
    await tester.pumpAndSettle();
    expect(resumeReads, 2);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets(
      'home reuses shelves across routes until pulled down with a mouse',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var recentRequests = 0;
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('/UserViews')) {
        return _page([_library('one', '家庭影院', 'movies')], 1);
      }
      final q = request.url.queryParameters;
      if (q['ParentId'] == 'one' && q['EnableTotalRecordCount'] == 'false') {
        recentRequests++;
        return _page([_item('m', 'Home cover', 'Movie')], 1);
      }
      return _page([], 0);
    }));
    await tester.pumpWidget(MaterialApp(
      home: LibraryPage(
        api: api,
        sessionStore: _SavedLogin(),
        openMediaDetails: (_, __) => const SizedBox.shrink(),
        openVideo: (_, __) => const SizedBox.shrink(),
        playMusic: (_, __, ___) {},
        stopMusic: () async {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(recentRequests, 1);
    expect(find.text('Home cover'), findsWidgets);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('刷新媒体库'), findsNothing);
    await _pickLibrary(tester, 'one');
    expect(find.widgetWithText(AppBar, '家庭影院'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Home cover'), findsWidgets);
    expect(recentRequests, 1);
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '搜索'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-home')));
    await tester.pumpAndSettle();
    expect(find.text('Home cover'), findsWidgets);
    expect(recentRequests, 1);
    await tester.tap(find.byKey(const ValueKey('library-home')));
    await tester.pumpAndSettle();
    final home = find.byKey(const PageStorageKey('screen-home'));
    await tester.dragFrom(
        tester.getTopLeft(home) + const Offset(540, 100), const Offset(0, 340),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(recentRequests, 2);
  });

  testWidgets(
      'desktop main tabs share the dock and settings subpages still open as routes',
      (
    tester,
  ) async {
    final api = JellyfinApi(
      client: MockClient((r) async {
        if (r.url.path.endsWith('/UserViews')) return _views();
        final parent = r.url.queryParameters['ParentId'];
        final type = r.url.queryParameters['IncludeItemTypes'];
        if (type == 'Movie' && parent == 'cinema4k') {
          return _page([_item('movie', 'Movie fixture', 'Movie')], 1);
        }
        if (type == 'Movie' && parent == 'kids') {
          return _page([_item('kids-one', 'Kids fixture', 'Movie')], 1);
        }
        return _page([], 0);
      }),
    );
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(1280, 720);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          api: api,
          sessionStore: _SavedLogin(),
          openMediaDetails: (_, __) => const SizedBox.shrink(),
          openVideo: (_, __) => const SizedBox.shrink(),
          playMusic: (_, __, ___) {},
          stopMusic: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dock = find.byKey(const ValueKey('desktop-cinema-dock'));
    expect(find.descendant(of: dock, matching: find.byType(InkWell)),
        findsNWidgets(4));
    expect(find.text('记录'), findsNothing);
    expect(tester.getBottomRight(dock).dy, 720);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '搜索'), findsOneWidget);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
    expect(dock, findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    await tester.tap(find.byKey(const ValueKey('library-home')));
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'cinema4k');
    await tester.pumpAndSettle();
    expect(find.text('Movie fixture'), findsOneWidget);
    expect(find.text('Kids fixture'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'kids');
    expect(find.text('Kids fixture'), findsOneWidget);
    expect(find.text('Movie fixture'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    view.physicalSize = const Size(620, 560);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
    expect(find.byType(Drawer), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    final original = PlaybackPreferences.hardwareAcceleration;
    addTearDown(() => PlaybackPreferences.hardwareAcceleration = original);
    await tester.tap(find.text('硬件解码'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '硬件解码'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(PlaybackPreferences.hardwareAcceleration, !original);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListTile, '硬件解码');
    expect(
        find.descendant(of: row, matching: find.text(original ? '已关闭' : '已启用')),
        findsOneWidget);
    expect(tester.widget<CinemaDock>(dock).selected, CinemaTab.settings);
    await tester.tap(find.byKey(const ValueKey('library-home')));
    await tester.pumpAndSettle();
    expect(tester.widget<CinemaDock>(dock).selected, CinemaTab.home);
    expect(tester.takeException(), isNull);
  });

  testWidgets('music tab finds singles missing from the mixed home listing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <http.Request>[];
    final api = JellyfinApi(
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/UserViews')) return _views();
        final type = request.url.queryParameters['IncludeItemTypes'];
        return type == 'Audio'
            ? _page([_item('single-id', 'Standalone FLAC', 'Audio')], 1)
            : _page([], type == 'Movie,Series,MusicAlbum' ? 850 : 0);
      }),
    );
    String? played;
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          api: api,
          sessionStore: _SavedLogin(),
          openMediaDetails: (api, item) => const SizedBox.shrink(),
          openVideo: (api, item) => const SizedBox.shrink(),
          playMusic: (api, track, queue) => played = track.id,
          stopMusic: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      requests.any((r) => r.url.queryParameters['IncludeItemTypes'] == 'Audio'),
      isFalse,
    );
    await _pickLibrary(tester, 'flac');
    await tester.pumpAndSettle();

    expect(find.text('Standalone FLAC'), findsOneWidget);
    await tester.tap(find.text('Standalone FLAC'));
    expect(played, 'single-id');
    final music = requests.where(
      (r) => {
        'MusicAlbum',
        'Audio',
      }.contains(r.url.queryParameters['IncludeItemTypes']),
    );
    expect(music.map((r) => r.url.queryParameters['IncludeItemTypes']), [
      'MusicAlbum',
      'Audio',
    ]);
    for (final request in music) {
      expect(request.url.path, '/jellyfin/Users/user-id/Items');
      expect(request.url.queryParameters['Recursive'], 'true');
      expect(request.url.queryParameters['ParentId'], 'flac');
    }
  });

  testWidgets(
    'library keeps video resume and refresh-on-return at the route boundary',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var catalogRequests = 0;
      var resumeRequests = 0;
      var recentRequests = 0;
      final api = JellyfinApi(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/Resume')) {
            resumeRequests++;
            return _page([
              {
                ..._item('movie-1', 'Resume Movie', 'Movie'),
                'RunTimeTicks': 15000000000,
                'UserData': {'PlaybackPositionTicks': 4200000000},
              },
            ], 1);
          }
          if (request.url.queryParameters['EnableTotalRecordCount'] ==
              'false') {
            recentRequests++;
          }
          if (request.url.path.endsWith('/UserViews')) {
            catalogRequests++;
            return _views();
          }
          return _page([], 0);
        }),
      );
      JellyfinItem? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryPage(
            api: api,
            sessionStore: _SavedLogin(),
            openMediaDetails: (_, item) => Text('Details ${item.id}'),
            openVideo: (client, item) {
              expect(identical(client, api), isTrue);
              opened = item;
              return const Scaffold(body: Text('Video route'));
            },
            playMusic: (_, item, queue) =>
                fail('A video should not start music'),
            stopMusic: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final resume = find.byTooltip('继续播放 Resume Movie');
      await tester.tap(resume);
      await tester.pumpAndSettle();
      expect(opened?.id, 'movie-1');
      expect(find.text('Video route'), findsOneWidget);
      expect(catalogRequests, 1);
      expect(resumeRequests, 1);
      final before = recentRequests;
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(catalogRequests, 1);
      expect(resumeRequests, 2);
      expect(recentRequests, before);
    },
  );

  testWidgets(
    'library sends scoped search pages and opens the chosen detail route',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final searchCalls = <Map<String, String>>[];
      final api = JellyfinApi(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/UserViews')) return _views();
          final query = request.url.queryParameters;
          if (query.containsKey('SearchTerm')) {
            searchCalls.add(query);
            if (query['StartIndex'] == '0') {
              return _page([_item('series-1', 'First Series', 'Series')], 2);
            }
            return _page([_item('series-2', 'Second Series', 'Series')], 2);
          }
          return _page([], 0);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryPage(
            api: api,
            sessionStore: _SavedLogin(),
            openMediaDetails: (_, item) =>
                Scaffold(body: Text('Details ${item.id}')),
            openVideo: (_, item) => const SizedBox.shrink(),
            playMusic: (_, item, queue) =>
                fail('A series should not start music'),
            stopMusic: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _pickLibrary(tester, 'jdrama');
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('搜索此媒体库'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '搜索 · 日剧库'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'series');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('First Series'), findsOneWidget);
      await tester.tap(find.text('已显示 1 / 2 · 加载更多'));
      await tester.pumpAndSettle();
      expect(searchCalls.map((query) => query['StartIndex']), ['0', '1']);
      expect(searchCalls.map((query) => query['ParentId']), [
        'jdrama',
        'jdrama',
      ]);
      expect(searchCalls.map((query) => query['IncludeItemTypes']), [
        'Series',
        'Series',
      ]);
      await tester.tap(find.text('Second Series'));
      await tester.pumpAndSettle();
      expect(find.text('Details series-2'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Second Series'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '日剧库'), findsOneWidget);
    },
  );

  testWidgets('search distinguishes same-title tracks by source file', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? selectedId;
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('/UserViews')) return _views();
      final query = request.url.queryParameters;
      if (query['SearchTerm'] != 'Same title') return _page([], 0);
      expect(query['IncludeItemTypes']!.split(','), contains('Video'));
      expect(query['Fields']!.split(','), contains('Path'));
      return _page([
        {
          ..._item('track-1', 'Same title', 'Audio'),
          'Path': '/music/Sample.flac',
        },
        {
          ..._item('track-2', 'Same title', 'Audio'),
          'Path': '/music/Sample.opus',
        },
      ], 2);
    }));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      home: LibraryPage(
        api: api,
        sessionStore: _SavedLogin(),
        openMediaDetails: (_, item) => const SizedBox.shrink(),
        openVideo: (_, item) => const SizedBox.shrink(),
        playMusic: (_, item, queue) => selectedId = item.id,
        stopMusic: () async {},
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Same title');
    await tester.pump();
    expect(find.text('服务器上没有匹配的媒体'), findsNothing);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == 'Same title'),
      findsNWidgets(2),
    );
    expect(find.text('Sample.flac'), findsOneWidget);
    await tester.tap(find.text('Sample.opus'));
    expect(selectedId, 'track-2');
  });

  testWidgets('music errors stay visible, retry works, and pages append', (
    tester,
  ) async {
    final offsets = <String>[];
    var fail = true;
    final api = JellyfinApi(
      client: MockClient((request) async {
        offsets.add(request.url.queryParameters['StartIndex']!);
        if (fail) return http.Response('failed', 500);
        return request.url.queryParameters['StartIndex'] == '0'
            ? _page([_item('album-1', 'First album', 'MusicAlbum')], 2)
            : _page([_item('album-2', 'Second album', 'MusicAlbum')], 2);
      }),
    );
    addTearDown(api.dispose);
    final saved = (await _SavedLogin().load())!;
    api.restoreSession(
      serverUrl: saved.serverUrl,
      savedToken: saved.token,
      savedUserId: saved.userId,
      savedUsername: saved.username,
    );
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MusicLibraryView(api: api, onOpen: (item) => opened = item.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('音乐加载失败：服务器请求失败：HTTP 500'), findsOneWidget);
    expect(find.text('没有可见的专辑'), findsNothing);
    fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(offsets, ['0', '0', '1']);
    expect(find.text('First album'), findsOneWidget);
    await tester.tap(find.text('Second album'));
    expect(opened, 'album-2');
  });
  testWidgets('album page plays chosen track with the full audio queue', (
    tester,
  ) async {
    final api = JellyfinApi(
      client: MockClient((request) async {
        expect(request.url.queryParameters['ParentId'], 'record');
        expect(request.url.queryParameters['IncludeItemTypes'], 'Audio');
        return _page([
          {
            ..._item('three', 'Third song', 'Audio'),
            'ParentIndexNumber': 2,
            'IndexNumber': 1,
          },
          {..._item('two', 'Second song', 'Audio'), 'IndexNumber': 2},
          {
            ..._item('one', 'First song', 'Audio'),
            'ParentIndexNumber': 1,
            'IndexNumber': 1,
          },
        ], 3);
      }),
    );
    addTearDown(api.dispose);
    final saved = (await _SavedLogin().load())!;
    api.restoreSession(
      serverUrl: saved.serverUrl,
      savedToken: saved.token,
      savedUserId: saved.userId,
      savedUsername: saved.username,
    );
    String? started;
    List<String>? queued;
    await tester.pumpWidget(
      MaterialApp(
        home: MusicAlbumPage(
          api: api,
          album: const JellyfinItem(
            id: 'record',
            name: 'Album Name',
            type: 'MusicAlbum',
          ),
          onPlay: (track, songs) {
            started = track.id;
            queued = songs.map((item) => item.id).toList();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('剧情简介'), findsNothing);
    await tester.tap(find.text('播放专辑'));
    expect(started, 'one');
    expect(queued, ['one', 'two', 'three']);
    await tester.tap(find.text('Second song'));
    expect(started, 'two');
    expect(queued, ['one', 'two', 'three']);
  });
}

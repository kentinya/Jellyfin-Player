import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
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

http.Response _page(List<Map<String, Object?>> items, {int? total}) =>
    http.Response(
      jsonEncode({'Items': items, 'TotalRecordCount': total ?? items.length}),
      200,
      headers: {'content-type': 'application/json'},
    );

Map<String, Object?> _view(String id, String name, String collectionType) => {
      'Id': id,
      'Name': name,
      'Type': 'CollectionFolder',
      'CollectionType': collectionType,
      'IsFolder': true,
    };

Map<String, Object?> _movie(String id, String name) =>
    {'Id': id, 'Name': name, 'Type': 'Movie'};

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
  testWidgets('generic Jellyfin Video appears in a video library and can open',
      (tester) async {
    final api = JellyfinApi(client: MockClient((request) async {
      final query = request.url.queryParameters;
      if (request.url.path == '/jf/UserViews') {
        return _page([_view('samples', '测试片库', 'homevideos')]);
      }
      if (request.url.path == '/jf/Items/sdr-clip/PlaybackInfo') {
        expect(request.method, 'GET');
        return http.Response(
            jsonEncode({
              'MediaSources': [
                {
                  'Id': 'original',
                  'Container': 'mp4',
                  'MediaStreams': [
                    {
                      'Type': 'Video',
                      'Codec': 'h264',
                      'Width': 480,
                      'Height': 480,
                    }
                  ],
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
      if (query['ParentId'] == 'samples' && query.containsKey('StartIndex')) {
        expect(query['IncludeItemTypes']!.split(','), contains('Video'));
        return _page([
          {'Id': 'sdr-clip', 'Name': '测试短片', 'Type': 'Video'},
        ]);
      }
      return _page([]);
    }));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(
      api: api,
      sessions: _Session(),
      playbackBuilder: (_, item) => Scaffold(body: Text('打开 ${item.type}')),
    ));
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'samples');
    await tester.tap(find.byKey(const ValueKey('mobile-item-sdr-clip')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('媒体规格'));
    await tester.pumpAndSettle();
    expect(find.text('H264'), findsOneWidget);
    expect(find.text('480 × 480'), findsOneWidget);
    Navigator.of(tester.element(find.text('H264'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(find.text('打开 Video'), findsOneWidget);
  });

  testWidgets(
      'same-type Jellyfin libraries stay separate and pagination is scoped',
      (tester) async {
    final requests = <(String, String?)>[];
    final api = JellyfinApi(client: MockClient((request) async {
      final query = request.url.queryParameters;
      if (request.url.path == '/jf/UserViews') {
        expect(query['UserId'], 'viewer');
        expect(query['IncludeHidden'], 'false');
        expect(query['IncludeExternalContent'], 'false');
        return _page([
          _view('hdr', '4K 收藏', 'movies'),
          _view('kids', '家庭影院', 'movies'),
          _view('archive', '旧档案', 'movies'),
          _view('music', '唱片库', 'music'),
        ]);
      }
      if (request.url.path == '/jf/Genres') return _page([]);
      final parent = query['ParentId'];
      if (parent == null) return _page([]);
      expect(query['Recursive'], 'true');
      if (query['EnableTotalRecordCount'] != 'false') {
        requests.add((parent, query['StartIndex']));
      }
      switch (parent) {
        case 'hdr':
          return query['StartIndex'] == '0'
              ? _page([_movie('a', 'HDR first')], total: 2)
              : _page([_movie('b', 'HDR second')], total: 2);
        case 'kids':
          return _page([_movie('k', 'Family film')]);
        case 'archive':
          return _page([_movie('g', 'Archive film')]);
        default:
          return _page([]);
      }
    }));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(api: api, sessions: _Session()));
    await tester.pumpAndSettle();

    await _pickLibrary(tester, 'hdr');
    expect(find.text('HDR first'), findsOneWidget);
    expect(find.text('Family film'), findsNothing);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('HDR second'), findsOneWidget);
    expect(requests, [('hdr', '0'), ('hdr', '1')]);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'kids');
    expect(find.text('Family film'), findsOneWidget);
    expect(find.text('HDR second'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'archive');
    expect(find.text('Archive film'), findsOneWidget);
    expect(requests.last, ('archive', '0'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-library-more')), findsOneWidget);
  });

  testWidgets(
      'film sort watched state and genre are sent to the selected library',
      (tester) async {
    final requests = <Map<String, String>>[];
    final api = JellyfinApi(client: MockClient((request) async {
      final query = request.url.queryParameters;
      if (request.url.path == '/jf/UserViews') {
        return _page([_view('hdr', '4K 收藏', 'movies')]);
      }
      if (request.url.path == '/jf/Genres') {
        expect(query['ParentId'], 'hdr');
        return _page([
          {'Id': 'science', 'Name': '科幻', 'Type': 'Genre'}
        ]);
      }
      if (query['ParentId'] != 'hdr') return _page([]);
      requests.add(query);
      return _page([_movie('a', 'Film')]);
    }));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MobileApp(api: api, sessions: _Session()));
    await tester.pumpAndSettle();
    await _pickLibrary(tester, 'hdr');
    expect(requests.last['SortBy'], 'DateCreated,SortName');

    Future<void> choose(String key, String label) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await choose('mobile-catalog-sort', '年份');
    await choose('mobile-catalog-watched', '未看');
    await choose('mobile-catalog-genre', '科幻');
    expect(requests.last['ParentId'], 'hdr');
    expect(requests.last['SortBy'], 'ProductionYear,SortName');
    expect(requests.last['IsPlayed'], 'false');
    expect(requests.last['GenreIds'], 'science');
    expect(requests.last['StartIndex'], '0');
  });
}

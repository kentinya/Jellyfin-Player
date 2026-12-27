import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/desktop_page_route.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/media_detail_page.dart';

const _movie = JellyfinItem(id: 'movie', name: 'Test Movie', type: 'Movie');
const _series = JellyfinItem(id: 'show', name: 'Test Series', type: 'Series');

JellyfinApi _api(Future<http.Response> Function(http.Request) respond) {
  final api = JellyfinApi(client: MockClient(respond));
  api.restoreSession(
    serverUrl: 'https://example.org/jf',
    savedToken: 'token',
    savedUserId: 'viewer',
    savedUsername: 'tester',
  );
  addTearDown(api.dispose);
  return api;
}

http.Response _json(Map<String, Object> data) =>
    http.Response(jsonEncode(data), 200,
        headers: {'content-type': 'application/json'});

Future<void> _mount(WidgetTester tester, JellyfinApi api, JellyfinItem item,
    Widget Function(JellyfinApi, JellyfinItem) video,
    {bool light = false, bool fromPlaybackCard = false}) async {
  await tester.binding.setSurfaceSize(const Size(1000, 675));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final actions = MediaDetailActions(
    videoPage: video,
    playMusic: (_, item, queue) =>
        fail('Unexpected music action for ${item.id}'),
  );
  final app = MaterialApp(
      home: fromPlaybackCard
          ? DetailPage.forPlaybackItem(api: api, item: item, actions: actions)
          : DetailPage(api: api, item: item, actions: actions));
  if (light) {
    FlutterSecureStorage.setMockInitialValues(
        {'cinema_appearance_v1': 'light'});
  }
  await tester.pumpWidget(light ? CinemaAppearanceScope(child: app) : app);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('detail slides in before loading richer content and back out',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 675));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var requests = 0;
    final api = _api((_) async {
      requests++;
      return _json({
        'Id': 'movie',
        'Name': 'Test Movie',
        'Type': 'Movie',
        'Overview': 'Fetched synopsis',
      });
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: Builder(
          builder: (context) => TextButton(
                onPressed: () => pushDesktopPage<void>(
                  context,
                  (_) => DetailPage(
                    api: api,
                    item: _movie,
                    actions: MediaDetailActions(
                      videoPage: (_, __) => const SizedBox.shrink(),
                      playMusic: (_, __, ___) {},
                    ),
                  ),
                  mediaDetail: true,
                ),
                child: const Text('查看媒体详情'),
              )),
    )));
    final slide = find.byKey(const ValueKey('desktop-detail-route-slide'));
    double offset() =>
        tester.widget<FractionalTranslation>(slide).translation.dx;
    await tester.tap(find.text('查看媒体详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(offset(), inExclusiveRange(0, 1));
    expect(requests, 0);
    await tester.pumpAndSettle();
    expect(find.text('Fetched synopsis'), findsOneWidget);
    expect(requests, 1);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(offset(), inExclusiveRange(0, 1));
    expect(find.text('查看媒体详情'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(slide, findsNothing);
  });

  testWidgets(
      'movie opens the injected player and refreshes progress on return',
      (tester) async {
    var requests = 0;
    final api = _api((request) async {
      expect(request.url.path, '/jf/Users/viewer/Items/movie');
      requests++;
      return _json({
        'Id': 'movie',
        'Name': 'Test Movie',
        'Type': 'Movie',
        'RunTimeTicks': 60000000000,
        'UserData': {'PlaybackPositionTicks': requests == 1 ? 0 : 7300000000},
      });
    });
    await _mount(tester, api, _movie, (client, item) {
      expect(identical(client, api), isTrue);
      expect(item.id, 'movie');
      expect(item.hasResume, isFalse);
      return const Scaffold(body: Text('Video destination'));
    });
    await tester.tap(find.text('播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    final slide = find.byKey(const ValueKey('video-route-slide'));
    expect(tester.widget<FractionalTranslation>(slide).translation.dx,
        allOf(greaterThan(0), lessThan(1)));
    await tester.pumpAndSettle();
    expect(find.text('Video destination'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('继续播放'), findsOneWidget);
  });

  testWidgets('a failed movie detail lookup still allows playback',
      (tester) async {
    final api = _api((_) async => http.Response('', 500));
    String? opened;
    await _mount(tester, api, _movie, (_, item) {
      opened = item.id;
      return const Scaffold(body: Text('Video destination'));
    });
    expect(find.text('详细信息暂不可用'), findsOneWidget);
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(opened, 'movie');
  });

  testWidgets('media info shows the selected original version without playback',
      (tester) async {
    var metadataRequests = 0;
    final api = _api((request) async {
      if (request.url.path.endsWith('/PlaybackInfo')) {
        expect(request.method, 'GET');
        metadataRequests++;
        return _json({
          'MediaSources': [
            {
              'Id': 'version-1',
              'Name': 'Master',
              'Container': 'mxf',
              'Bitrate': 460000000,
              'MediaStreams': [
                {
                  'Type': 'Video',
                  'Codec': 'prores',
                  'Width': 3840,
                  'Height': 2160
                },
                {'Type': 'Audio', 'Codec': 'flac', 'Channels': 6},
              ],
            },
            {
              'Id': 'version-2',
              'Name': 'Alternative',
              'Container': 'mkv',
              'MediaStreams': [
                {
                  'Type': 'Subtitle',
                  'Codec': 'ass',
                  'Language': 'chi',
                  'IsExternal': true
                },
              ],
            },
          ],
        });
      }
      return _json({'Id': 'movie', 'Name': 'Test Movie', 'Type': 'Movie'});
    });
    await _mount(
        tester, api, _movie, (_, __) => fail('Media info opened a player'),
        light: true);
    expect(Theme.of(tester.element(find.byType(AppBar))).brightness,
        Brightness.light);
    expect(metadataRequests, 0);
    await tester.tap(find.text('媒体信息'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final expand = find.byKey(const ValueKey('desktop-media-info-expand'));
    expect(tester.widget<ScaleTransition>(expand).scale.value,
        inExclusiveRange(.93, 1));
    await tester.pumpAndSettle();
    expect(metadataRequests, 1);
    expect(tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        CinemaGlassPalette.light.surface);
    expect(find.textContaining('PRORES · 3840 × 2160'), findsOneWidget);
    expect(find.textContaining('FLAC · 6 声道'), findsOneWidget);
    expect(find.textContaining('总码率  460.00 Mbps'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('版本 2 · Alternative').last);
    await tester.pumpAndSettle();
    expect(find.text('ASS · 中文 · 外挂'), findsOneWidget);
    expect(metadataRequests, 1);
    await tester.tap(find.text('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.widget<ScaleTransition>(expand).scale.value,
        inExclusiveRange(.93, 1));
    await tester.pumpAndSettle();
    expect(expand, findsNothing);
  });

  testWidgets(
      'series retries the episode query, then dispatches the selected season episode',
      (tester) async {
    var episodeRequests = 0;
    final api = _api((request) async {
      if (request.url.path == '/jf/Shows/show/Episodes') {
        expect(request.url.queryParameters['UserId'], 'viewer');
        if (++episodeRequests == 1) return http.Response('', 500);
        return _json({
          'Items': [
            {
              'Id': 's1e1',
              'Name': 'Pilot',
              'Type': 'Episode',
              'ParentIndexNumber': 1,
              'IndexNumber': 1,
              'SeriesId': 'show'
            },
            {
              'Id': 's2e1',
              'Name': 'New Season',
              'Type': 'Episode',
              'ParentIndexNumber': 2,
              'IndexNumber': 1,
              'SeriesId': 'show',
              'RunTimeTicks': 30000000000,
              'UserData': {'PlaybackPositionTicks': 1300000000}
            },
          ],
          'TotalRecordCount': 2,
        });
      }
      expect(request.url.path, '/jf/Users/viewer/Items/show');
      return _json({'Id': 'show', 'Name': 'Test Series', 'Type': 'Series'});
    });
    JellyfinItem? opened;
    await _mount(tester, api, _series, (client, item) {
      expect(identical(client, api), isTrue);
      opened = item;
      return const Scaffold(body: Text('Episode destination'));
    });
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(episodeRequests, 2);
    expect(find.textContaining('Pilot'), findsOneWidget);
    await tester.tap(find.text('第 2 季'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pilot'), findsNothing);
    await tester.tap(find.textContaining('New Season'));
    await tester.pumpAndSettle();
    expect(find.text('Episode destination'), findsOneWidget);
    expect(opened?.id, 's2e1');
    expect(opened?.resumeAt, const Duration(seconds: 130));
  });

  for (final fromCard in [true, false]) {
    testWidgets('series details locate the source episode (home: $fromCard)',
        (tester) async {
      Map<String, Object> episode(int season, int index) => {
            'Id': 's${season}e$index',
            'Name': '在看 S$season E$index',
            'Type': 'Episode',
            'SeriesId': 'show',
            'SeriesName': _series.name,
            'ParentIndexNumber': season,
            'IndexNumber': index,
          };
      final api = _api((request) async {
        switch (request.url.path) {
          case '/jf/Shows/show/Episodes':
            return _json({
              'Items': [
                episode(1, 1),
                for (var index = 1; index <= 35; index++) episode(2, index),
              ],
            });
          case '/jf/Users/viewer/Items/show':
            return _json(
                {'Id': 'show', 'Name': _series.name, 'Type': 'Series'});
          case '/jf/Users/viewer/Items/s2e30':
            return _json(episode(2, 30));
        }
        return http.Response('', 404);
      });
      JellyfinItem? played;
      await _mount(tester, api, JellyfinItem.fromJson(episode(2, 30)),
          (_, item) {
        played = item;
        return const Scaffold(body: Text('Episode destination'));
      }, fromPlaybackCard: fromCard);
      if (!fromCard) {
        await tester.tap(find.text('查看全部剧集'));
        await tester.pumpAndSettle();
      }
      expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '第 2 季'))
              .selected,
          isTrue);
      expect(find.text('当前集').hitTestable(), findsOneWidget);
      final current = find.textContaining('在看 S2 E30').hitTestable();
      expect(current, findsOneWidget);
      expect(played, isNull);
      await tester.tap(current);
      await tester.pumpAndSettle();
      expect(played?.id, 's2e30');
    });
  }
}

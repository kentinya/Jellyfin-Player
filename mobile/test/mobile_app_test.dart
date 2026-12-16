// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_cinema_mobile/mobile_video.dart';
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

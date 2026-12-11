import 'dart:convert';

// Keep the existing Flutter Material import for SDK compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/main.dart';
import 'package:jellyfin_universal_player/music_library_view.dart';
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

http.Response _page(List<Map<String, String>> items, int total) =>
    http.Response(
      jsonEncode({'Items': items, 'TotalRecordCount': total}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, String> _item(String id, String name, String type) =>
    {'Id': id, 'Name': name, 'Type': type};

void main() {
  testWidgets('music tab finds singles missing from the mixed home listing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <http.Request>[];
    final api = JellyfinApi(client: MockClient((request) async {
      requests.add(request);
      final type = request.url.queryParameters['IncludeItemTypes'];
      return type == 'Audio'
          ? _page([_item('single-id', 'Standalone FLAC', 'Audio')], 1)
          : _page([], type == 'Movie,Series,MusicAlbum' ? 850 : 0);
    }));
    await tester.pumpWidget(MaterialApp(
      home: CinemaHome(api: api, sessionStore: _SavedLogin()),
    ));
    await tester.pumpAndSettle();
    expect(
        requests
            .any((r) => r.url.queryParameters['IncludeItemTypes'] == 'Audio'),
        isFalse);
    await tester.tap(find.widgetWithText(ListTile, '音乐'));
    await tester.pumpAndSettle();

    expect(find.text('Standalone FLAC'), findsOneWidget);
    final music = requests.where((r) => {'MusicAlbum', 'Audio'}
        .contains(r.url.queryParameters['IncludeItemTypes']));
    expect(music.map((r) => r.url.queryParameters['IncludeItemTypes']),
        ['MusicAlbum', 'Audio']);
    for (final request in music) {
      expect(request.url.path, '/jellyfin/Users/user-id/Items');
      expect(request.url.queryParameters['Recursive'], 'true');
    }
  });

  testWidgets('music errors stay visible, retry works, and pages append', (
    tester,
  ) async {
    final offsets = <String>[];
    var fail = true;
    final api = JellyfinApi(client: MockClient((request) async {
      offsets.add(request.url.queryParameters['StartIndex']!);
      if (fail) return http.Response('failed', 500);
      return request.url.queryParameters['StartIndex'] == '0'
          ? _page([_item('album-1', 'First album', 'MusicAlbum')], 2)
          : _page([_item('album-2', 'Second album', 'MusicAlbum')], 2);
    }));
    addTearDown(api.dispose);
    final saved = (await _SavedLogin().load())!;
    api.restoreSession(
        serverUrl: saved.serverUrl,
        savedToken: saved.token,
        savedUserId: saved.userId,
        savedUsername: saved.username);
    String? opened;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: MusicLibraryView(api: api, onOpen: (item) => opened = item.id),
    )));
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
    final api = JellyfinApi(client: MockClient((request) async {
      expect(request.url.queryParameters['ParentId'], 'record');
      expect(request.url.queryParameters['IncludeItemTypes'], 'Audio');
      return _page([
        _item('one', 'First song', 'Audio'),
        _item('two', 'Second song', 'Audio'),
      ], 2);
    }));
    addTearDown(api.dispose);
    final saved = (await _SavedLogin().load())!;
    api.restoreSession(
        serverUrl: saved.serverUrl,
        savedToken: saved.token,
        savedUserId: saved.userId,
        savedUsername: saved.username);
    String? started;
    List<String>? queued;
    await tester.pumpWidget(MaterialApp(
        home: MusicAlbumPage(
      api: api,
      album: const JellyfinItem(
          id: 'record', name: 'Album Name', type: 'MusicAlbum'),
      onPlay: (track, songs) {
        started = track.id;
        queued = songs.map((item) => item.id).toList();
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('剧情简介'), findsNothing);
    await tester.tap(find.text('Second song'));
    expect(started, 'two');
    expect(queued, ['one', 'two']);
  });
}

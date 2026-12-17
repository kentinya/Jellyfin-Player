import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('visible views retain server IDs, order and names on the legacy route',
      () async {
    final paths = <String>[];
    final api = JellyfinApi(client: MockClient((request) async {
      paths.add(request.url.path);
      expect(request.url.queryParameters['IncludeExternalContent'], 'false');
      expect(request.url.queryParameters['IncludeHidden'], 'false');
      if (request.url.path.endsWith('/UserViews')) {
        expect(request.url.queryParameters['UserId'], 'viewer');
        return http.Response('', 404);
      }
      return http.Response(
        jsonEncode({
          'Items': [
            {'Id': 'z', 'Name': '4K 影院', 'CollectionType': 'Movies'},
            {'Id': 'hidden-special', 'Name': '直播', 'CollectionType': 'livetv'},
            {'Id': 'a', 'Name': '收藏影视', 'IsFolder': true},
            {'Id': 'z', 'Name': '重复条目', 'CollectionType': 'movies'},
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }))
      ..restoreSession(
        serverUrl: 'https://example.test/jellyfin',
        savedToken: 'test-token',
        savedUserId: 'viewer',
        savedUsername: 'Viewer',
      );
    addTearDown(api.dispose);
    final libraries = await api.fetchLibraries();
    expect(paths, ['/jellyfin/UserViews', '/jellyfin/Users/viewer/Views']);
    expect(libraries.map((view) => view.id), ['z', 'a']);
    expect(libraries.map((view) => view.name), ['4K 影院', '收藏影视']);
    expect(libraries.first.isMovies, isTrue);
    expect(libraries.last.catalogKind, VideoLibraryKind.mixed);
  });
}

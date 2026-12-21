import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('server search preserves reverse proxy, token, types, pagination', () async {
    final calls = <http.Request>[];
    final api = JellyfinApi(deviceId: 'test', client: MockClient((r) async {
      calls.add(r);
      if (r.url.path.endsWith('/AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken': 'secret', 'User': {'Id': 'u1'}}), 200);
      }
      return http.Response(jsonEncode({
        'TotalRecordCount': 53,
        'Items': [{'Id': 'movie51', 'Name': 'Example', 'Type': 'Movie'}]
      }), 200);
    }));
    api.setServer('https://example.com/jellyfin');
    await api.login('u', 'p');
    final page = await api.searchItems('  中文 测试  ', types: 'Movie', startIndex: 48);
    expect(page.total, 53);
    expect(page.items.single.name, 'Example');
    final request = calls.last;
    expect(request.url.path, '/jellyfin/Users/u1/Items');
    expect(request.url.queryParameters['SearchTerm'], '中文 测试');
    expect(request.url.queryParameters['StartIndex'], '48');
    expect(request.url.queryParameters['Limit'], '48');
    expect(request.url.queryParameters['IncludeItemTypes'], 'Movie');
    expect(request.headers.entries
        .firstWhere((entry) => entry.key.toLowerCase() == 'authorization')
        .value, contains('Token="secret"'));
    api.dispose();
  });

  test('empty query does not hit network and invalid paging is rejected', () async {
    var hits = 0;
    final api = JellyfinApi(deviceId: 'test', client: MockClient((r) async {
      hits++;
      return http.Response('{}', 200);
    }));
    api.restoreSession(serverUrl: 'https://example.com', savedToken: 'token',
      savedUserId: 'u1', savedUsername: 'user');
    expect((await api.searchItems('  ')).items, isEmpty);
    expect(hits, 0);
    await expectLater(api.searchItems('movie', limit: 101), throwsArgumentError);
    expect(hits, 0);
    api.dispose();
  });

  test('item ID search keeps the library and excludes unrelated results',
      () async {
    const id = '0123456789abcdef0123456789abcdef';
    final api = JellyfinApi(deviceId: 'test', client: MockClient((request) async {
      final query = request.url.queryParameters;
      expect(query['Ids'], id);
      expect(query.containsKey('SearchTerm'), isFalse);
      expect(query['ParentId'], 'library-id');
      expect(query['IncludeItemTypes'], 'Movie,Video');
      expect(query['Fields']!.split(','), contains('Path'));
      return http.Response(jsonEncode({
        'TotalRecordCount': 2,
        'Items': [
          {'Id': 'other', 'Name': 'Same title', 'Type': 'Movie'},
          {
            'Id': id,
            'Name': 'Same title',
            'Type': 'Video',
            'Path': r'D:\Media\Example.m2v',
          },
        ],
      }), 200);
    }))
      ..restoreSession(serverUrl: 'https://example.com', savedToken: 'token',
        savedUserId: 'u1', savedUsername: 'user');
    addTearDown(api.dispose);

    const library = JellyfinLibrary(
      id: 'library-id', name: 'Movies', collectionType: 'movies',
    );
    final page = await api.searchItems(
      'id:01234567-89AB-CDEF-0123-456789ABCDEF',
      types: library.searchTypes,
      parentId: library.id,
      includeFileName: true,
    );
    expect(page.total, 1);
    expect(page.items.single.id, id);
    expect(page.items.single.fileName, 'Example.m2v');
    expect(page.items.single.playable, isTrue);
  });

  test('server error does not silently appear as empty search results', () async {
    final api = JellyfinApi(deviceId: 'test', client: MockClient((_) async => http.Response('down', 503)));
    api.restoreSession(serverUrl: 'https://example.com', savedToken: 'token',
      savedUserId: 'u1', savedUsername: 'user');
    await expectLater(api.searchItems('movie'), throwsA(isA<JellyfinApiException>()));
    api.dispose();
  });
}

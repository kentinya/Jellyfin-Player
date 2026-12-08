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

  test('server error does not silently appear as empty search results', () async {
    final api = JellyfinApi(deviceId: 'test', client: MockClient((_) async => http.Response('down', 503)));
    api.restoreSession(serverUrl: 'https://example.com', savedToken: 'token',
      savedUserId: 'u1', savedUsername: 'user');
    await expectLater(api.searchItems('movie'), throwsA(isA<JellyfinApiException>()));
    api.dispose();
  });
}

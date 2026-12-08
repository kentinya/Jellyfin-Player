import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('resume and next up use server lists with auth and proxy prefix', () async {
    final calls = <http.Request>[];
    final api = JellyfinApi(deviceId: 'test', client: MockClient((r) async {
      calls.add(r);
      if (r.url.path.endsWith('/AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken': 'token', 'User': {'Id': 'user'}}), 200);
      }
      if (r.url.path.endsWith('/Resume')) {
        return http.Response(jsonEncode({'Items': [
          {'Id': 'm1', 'Name': 'Movie', 'Type': 'Movie',
           'RunTimeTicks': 100000000, 'UserData': {'PlaybackPositionTicks': 50000000}},
        ]}), 200);
      }
      if (r.url.path.endsWith('/NextUp')) {
        return http.Response(jsonEncode({'Items': [
          {'Id': 'e1', 'Name': 'Episode', 'Type': 'Episode', 'SeriesId': 's1'},
        ]}), 200);
      }
      return http.Response('', 404);
    }));
    api.setServer('https://example.org/jellyfin');
    await api.login('user', 'password');
    final resume = await api.fetchResume();
    final next = await api.fetchNextUp();
    expect(resume.single.hasResume, isTrue);
    expect(next.single.seriesId, 's1');
    expect(calls[1].url.path, '/jellyfin/Users/user/Items/Resume');
    expect(calls[2].url.queryParameters['UserId'], 'user');
    expect(calls[1].headers.entries
        .firstWhere((entry) => entry.key.toLowerCase() == 'authorization')
        .value, contains('Token="token"'));
    api.dispose();
  });

  test('adjacent episodes skips earlier and current episodes', () async {
    final api = JellyfinApi(deviceId: 'test', client: MockClient((r) async {
      if (r.url.path.endsWith('/AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken': 'token', 'User': {'Id': 'user'}}), 200);
      }
      expect(r.url.path, '/Shows/series/Episodes');
      expect(r.url.queryParameters['AdjacentTo'], 'second');
      return http.Response(jsonEncode({'Items': [
        {'Id': 'first', 'Name': 'First', 'Type': 'Episode', 'ParentIndexNumber': 1, 'IndexNumber': 1},
        {'Id': 'second', 'Name': 'Second', 'Type': 'Episode', 'ParentIndexNumber': 1, 'IndexNumber': 2},
        {'Id': 'third', 'Name': 'Third', 'Type': 'Episode', 'ParentIndexNumber': 1, 'IndexNumber': 3},
      ]}), 200);
    }));
    api.setServer('https://example.org');
    await api.login('user', 'password');
    final item = JellyfinItem.fromJson({'Id': 'second', 'Name': 'Second',
      'Type': 'Episode', 'SeriesId': 'series', 'ParentIndexNumber': 1, 'IndexNumber': 2});
    expect((await api.fetchNextEpisode(item))?.id, 'third');
    api.dispose();
  });
}

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('episode list groups seasons numerically and retains watched state', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'token','User':{'Id':'u'}}), 200);
      }
      expect(request.url.path, '/jellyfin/Shows/show/Episodes');
      expect(request.url.queryParameters['UserId'], 'u');
      expect(request.url.queryParameters['EnableUserData'], 'true');
      return http.Response(jsonEncode({'Items': [
        {'Id':'3','Type':'Episode','Name':'Third','ParentIndexNumber':2,'IndexNumber':1},
        {'Id':'2','Type':'Episode','Name':'Second','ParentIndexNumber':1,'IndexNumber':10},
        {'Id':'1','Type':'Episode','Name':'First','ParentIndexNumber':1,'IndexNumber':2,
          'UserData': {'Played':true}},
        {'Id':'0','Type':'Episode','Name':'Special','ParentIndexNumber':0,'IndexNumber':1},
      ],'TotalRecordCount':4}), 200);
    }));
    api.setServer('https://example.test/jellyfin');
    await api.login('user','password');
    final episodes = await api.fetchSeriesEpisodes('show');
    expect(episodes.map((item) => item.id), ['0','1','2','3']);
    expect(episodes[1].played, true);
    api.dispose();
  });
  test('long series is paginated without duplicates', () async {
    final offsets = <String>[];
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'token','User':{'Id':'u'}}), 200);
      }
      final offset = request.url.queryParameters['StartIndex']!;
      offsets.add(offset);
      final start = int.parse(offset);
      final items = List.generate(start == 0 ? 200 : 2, (index) => {
        'Id':'${start + index}', 'Type':'Episode', 'Name':'Episode ${start + index}',
        'ParentIndexNumber':1, 'IndexNumber':start + index,
      });
      return http.Response(jsonEncode({'Items':items,'TotalRecordCount':202}), 200);
    }));
    api.setServer('https://example.test');
    await api.login('user','password');
    final episodes = await api.fetchSeriesEpisodes('long');
    expect(offsets, ['0','200']);
    expect(episodes.length, 202);
    expect(episodes.last.id, '201');
    api.dispose();
  });
}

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
}

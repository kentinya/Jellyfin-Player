import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('lists every playable source and only same-origin external subtitles', () async {
    final api = JellyfinApi(deviceId: 'unit-test', client: MockClient((r) async {
      if (r.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'test','User':{'Id':'u'}}), 200);
      }
      return http.Response(jsonEncode({'PlaySessionId':'session','MediaSources':[
        {'Id':'a', 'Name':'4K', 'Container':'mkv', 'Bitrate':35000000,
         'SupportsDirectPlay':true, 'MediaStreams':[
           {'Type':'Subtitle','IsExternal':true,'DisplayTitle':'中文 SRT',
            'DeliveryUrl':'/Videos/item/a/Subtitles/0/Stream.srt'},
           {'Type':'Subtitle','IsExternal':true,'DeliveryUrl':'https://other.test/private.srt'},
           {'Type':'Subtitle','IsExternal':false,'DeliveryUrl':'/ignored'}]},
        {'Id':'b','Name':'1080p', 'SupportsDirectPlay':false,
         'TranscodingUrl':'/Videos/item/master.m3u8?session=abc'},
        {'Id':'c','SupportsDirectPlay':false}
      ]}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }));
    api.setServer('https://jellyfin.test/proxy');
    await api.login('name', 'pw');
    final plans = await api.negotiateSources(JellyfinItem.fromJson(
        {'Id':'item','Name':'Movie','Type':'Movie'}));
    expect(plans.length, 2);
    expect(plans.first.displayName, contains('35.0 Mbps'));
    expect(plans.first.externalSubtitles.length, 1);
    expect(plans.first.externalSubtitles.first.label, '中文 SRT');
    expect(plans.first.externalSubtitles.first.uri.path,
        '/proxy/Videos/item/a/Subtitles/0/Stream.srt');
    expect(plans.last.transcodeFirst, isTrue);
    expect(plans.last.transcodeUrl!.queryParameters['session'], 'abc');
    api.dispose();
  });

  test('subtitle download uses auth header and rejects redirects', () async {
    final seen = <http.Request>[];
    final api = JellyfinApi(deviceId: 'test', client: MockClient((r) async {
      seen.add(r);
      if (r.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'secret','User':{'Id':'u'}}), 200);
      }
      if (r.url.path.endsWith('subtitle.srt')) {
        return http.Response('1\n00:00:01,000 --> 00:00:02,000\nHello', 200);
      }
      return http.Response('', 302, headers: {'location':'https://other.test/'});
    }));
    api.setServer('https://example.test/proxy');
    await api.login('a', 'b');
    final content = await api.downloadSubtitle(ExternalSubtitle(
      label: 'English', uri: api.resolveMediaUrl('/subtitle.srt')));
    expect(content, contains('Hello'));
    expect(seen.last.headers.entries
        .firstWhere((entry) => entry.key.toLowerCase() == 'authorization')
        .value, contains('Token="secret"'));
    expect(seen.last.url.queryParameters.containsKey('api_key'), false);
    await expectLater(api.downloadSubtitle(ExternalSubtitle(
      label: 'redirect', uri: api.resolveMediaUrl('/redirect'))),
      throwsA(isA<JellyfinApiException>()));
    api.dispose();
  });

  test('rejects protocol-relative and cross-origin urls', () {
    final api = JellyfinApi(deviceId: 'unit-test');
    api.setServer('https://example.test/prefix');
    expect(() => api.resolveMediaUrl('//evil.test/stream'),
        throwsA(isA<JellyfinApiException>()));
    expect(() => api.resolveMediaUrl('http://example.test/sub.srt'),
        throwsA(isA<JellyfinApiException>()));
    expect(api.resolveMediaUrl('/prefix/stream').path, '/prefix/stream');
    expect(api.resolveMediaUrl('/stream').path, '/prefix/stream');
    api.dispose();
  });
}

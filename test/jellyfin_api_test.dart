import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/app_version.dart';

void main() {
  test('server URL keeps reverse proxy path', () {
    final api = JellyfinApi(deviceId: 'test-device');
    api.setServer('https://example.org/jellyfin/');
    expect(api.endpoint('Users/Me').toString(), 'https://example.org/jellyfin/Users/Me');
    api.dispose();
  });

  test('the optional avatar uses the active account without invalidating it',
      () async {
    var status = 401;
    final api = JellyfinApi(client: MockClient((request) async {
      expect(request.url.path, '/jellyfin/Users/viewer/Images/Primary');
      expect(request.url.queryParameters, {
        'maxWidth': '128', 'maxHeight': '128', 'quality': '85',
      });
      expect(request.headers['authorization'], contains('Token="session-token"'));
      return http.Response.bytes([0, 1, 2], status,
          headers: {'content-type': 'image/png'});
    }))
      ..restoreSession(
        serverUrl: 'https://example.org/jellyfin',
        savedToken: 'session-token',
        savedUserId: 'viewer',
        savedUsername: 'viewer',
      );
    addTearDown(api.dispose);
    api.onSessionExpired = () => fail('Avatar must not end the session');
    expect(await api.fetchCurrentUserAvatar(), isNull);
    expect(api.token, 'session-token');
    status = 200;
    expect(await api.fetchCurrentUserAvatar(), [0, 1, 2]);
  });

  test('fetches item metadata scoped to the current user', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      expect(request.url.path, '/jellyfin/Items/show-id');
      expect(request.url.queryParameters, {'userId': 'viewer'});
      expect(request.headers['authorization'], contains('Token="session-token"'));
      return http.Response(jsonEncode({
        'Id': 'show-id',
        'Name': 'Sample show',
        'Type': 'Series',
        'Overview': 'Show synopsis',
      }), 200);
    }))
      ..restoreSession(
        serverUrl: 'https://example.org/jellyfin',
        savedToken: 'session-token',
        savedUserId: 'viewer',
        savedUsername: 'viewer',
      );
    addTearDown(api.dispose);
    final show = await api.fetchItem('show-id');
    expect(show.type, 'Series');
    expect(show.overview, 'Show synopsis');
  });

  test('reject invalid scheme and embedded user info', () {
    final api = JellyfinApi(deviceId: 'test-device');
    expect(() => api.setServer('localhost:8096'), throwsFormatException);
    expect(() => api.setServer('https://name:pass@example.com'), throwsFormatException);
    api.dispose();
  });

  test('login sends the modern MediaBrowser Authorization identity', () async {
    late http.Request sentRequest;
    final api = JellyfinApi(
      deviceId: 'test-device',
      client: MockClient((request) async {
        sentRequest = request;
        return http.Response(jsonEncode({
          'AccessToken': 'access-token',
          'User': {'Id': 'user-id'},
          'ServerName': 'Test Jellyfin',
        }), 200);
      }),
    );
    addTearDown(api.dispose);
    api.setServer('https://example.org/jellyfin');

    await api.login('alice', 'secret');

    final authorization = sentRequest.headers.entries
        .firstWhere((entry) => entry.key.toLowerCase() == 'authorization')
        .value;
    expect(authorization, contains('MediaBrowser'));
    expect(authorization, contains('Client="Jellyfin Cinema"'));
    expect(authorization, contains('Device="Windows Desktop"'));
    expect(authorization, contains('DeviceId="test-device"'));
    expect(authorization, contains('Version="$appVersion"'));
    expect(authorization, isNot(contains('Token=')));
    expect(sentRequest.headers.containsKey('x-emby-authorization'), isFalse);
    expect(jsonDecode(sentRequest.body), {
      'Username': 'alice',
      'Pw': 'secret',
    });
    expect(api.headers['Authorization'], contains('Token="access-token"'));
  });

  test('malformed JSON bytes are reported as a response failure on login', () async {
    var attempts = 0;
    final api = JellyfinApi(client: MockClient((_) async {
      attempts++;
      return http.Response.bytes([0x80, 0x81], 200,
          headers: {'content-type': 'application/json'});
    }))..setServer('http://10.0.0.111:8096');
    addTearDown(api.dispose);
    await expectLater(api.login('viewer', 'example'),
        throwsA(isA<JellyfinApiException>()
            .having((e) => e.kind, 'kind', JellyfinFailureKind.invalidResponse)
            .having((e) => e.message, 'message', contains('UTF-8 JSON'))));
    expect(attempts, 1);
    expect(api.token, isNull);
  });

  test('HTML API response is not mistaken for an offline server', () async {
    final api = JellyfinApi(client: MockClient((_) async =>
        http.Response('<html>proxy failure</html>', 200,
            headers: {'content-type': 'text/html; charset=utf-8'})))
      ..setServer('http://10.0.0.111:8096');
    addTearDown(api.dispose);
    await expectLater(api.login('viewer', 'example'),
        throwsA(isA<JellyfinApiException>()
            .having((e) => e.kind, 'kind', JellyfinFailureKind.invalidResponse)
            .having((e) => e.message, 'message', contains('返回了网页'))
            .having((e) => e.message, 'message', isNot(contains('proxy failure')))));
  });

  test('retry same version once without forced server subtitle, not a guessed stream', () async {
    final requests = <Map<String, dynamic>>[];
    final api = JellyfinApi(client: MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      requests.add(body);
      return http.Response(jsonEncode({
        'MediaSources': [{
          'Id': 'source',
          'Container': 'mkv',
          'DefaultSubtitleStreamIndex': 3,
          'SupportsDirectPlay': body['SubtitleStreamIndex'] == -1,
          'SupportsDirectStream': false,
          'MediaStreams': [
            {'Type': 'Subtitle', 'Index': 3, 'Codec': 'pgssub', 'IsForced': true},
          ],
        }],
      }), 200);
    }))..restoreSession(serverUrl: 'https://jellyfin.test/jf',
        savedToken: 'test', savedUserId: 'test', savedUsername: 'test');
    addTearDown(api.dispose);
    final result = await api.negotiateSources(
        const JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie'),
        directPlayOnly: true);
    expect(requests, hasLength(2));
    expect(requests.last['MediaSourceId'], 'source');
    expect(requests.last['SubtitleStreamIndex'], -1);
    expect(requests.every((r) => r['EnableTranscoding'] == false), isTrue);
    expect(result.single.supportsDirectPlay, isTrue);
    expect(result.single.tracks.single.codec, 'pgssub');
  });

  test('resume ticks convert to duration', () {
    final item = JellyfinItem.fromJson({
      'Id': '123', 'Name': 'Episode', 'Type': 'Episode',
      'UserData': {'PlaybackPositionTicks': 20000000},
    });
    expect(item.resumeAt, const Duration(seconds: 2));
    expect(item.playable, isTrue);
  });
}

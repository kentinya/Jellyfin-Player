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

  test('resume ticks convert to duration', () {
    final item = JellyfinItem.fromJson({
      'Id': '123', 'Name': 'Episode', 'Type': 'Episode',
      'UserData': {'PlaybackPositionTicks': 20000000},
    });
    expect(item.resumeAt, const Duration(seconds: 2));
    expect(item.playable, isTrue);
  });
}

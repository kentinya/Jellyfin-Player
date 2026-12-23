import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/desktop_original_playback.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

const movie = JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie');

JellyfinApi playbackApi(Map<String, Object?> Function() response) {
  final api = JellyfinApi(client: MockClient((request) async {
    expect(request.url.path, '/jf/Items/movie/PlaybackInfo');
    return http.Response(jsonEncode(response()), 200);
  }))
    ..restoreSession(
      serverUrl: 'https://example.test/jf',
      savedToken: 'token',
      savedUserId: 'user',
      savedUsername: 'User',
    );
  addTearDown(api.dispose);
  return api;
}

void main() {
  const noCompatible = 'Jellyfin 未找到与本次直放请求兼容的媒体流（NoCompatibleStream）。';
  const messages = {
    'NotAllowed': 'Jellyfin 不允许本次播放（NotAllowed）。请检查当前账号的播放权限。',
    'NoCompatibleStream': noCompatible,
    'RateLimitExceeded': '本次播放请求超过了 Jellyfin 的速率限制（RateLimitExceeded）。请稍后重试。',
  };
  for (final entry in messages.entries) {
    test('desktop explains PlaybackInfo ${entry.key}', () async {
      final api =
          playbackApi(() => {'ErrorCode': entry.key, 'MediaSources': []});
      await expectLater(
        negotiateDesktopOriginal(api, movie),
        throwsA(isA<JellyfinApiException>()
            .having((error) => error.message, 'message', entry.value)),
      );
    });
  }

  test('unknown server codes retain the existing API message', () async {
    final api = playbackApi(() => {'ErrorCode': 'OtherFailure'});
    await expectLater(
      negotiateDesktopOriginal(api, movie),
      throwsA(isA<JellyfinApiException>().having(
          (error) => error.message, 'message', 'Jellyfin 播放请求失败：OtherFailure')),
    );
  });

  test('no error code retains the generic direct-play failure', () async {
    final api = playbackApi(() => {'MediaSources': []});
    await expectLater(
      negotiateDesktopOriginal(api, movie),
      throwsA(isA<JellyfinNoPlaybackPath>()
          .having((error) => error.message, 'message', 'Jellyfin 没有返回可直放的原片。')),
    );
  });

  test('preserve a failure reported only on the subtitle retry', () async {
    var requests = 0;
    final api = playbackApi(() {
      if (++requests > 1) return {'ErrorCode': 'NoCompatibleStream'};
      return {
        'MediaSources': [
          {
            'Id': 'source',
            'SupportsDirectPlay': false,
            'MediaStreams': [
              {'Type': 'Subtitle', 'IsExternal': false},
            ],
          }
        ],
      };
    });
    await expectLater(
      negotiateDesktopOriginal(api, movie),
      throwsA(isA<JellyfinNoPlaybackPath>()
          .having((error) => error.message, 'message', noCompatible)),
    );
    expect(requests, 2);
  });
}

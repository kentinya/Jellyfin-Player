import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/music_lyrics.dart';

void main() {
  test('loads UTF-8 Jellyfin lyrics, uses absolute ticks, handles empty gaps',
      () async {
    final api = JellyfinApi(client: MockClient((request) async {
      expect(request.url.path, '/jf/Audio/song/Lyrics');
      expect(request.headers.values.join(' '), contains('Token="token"'));
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'Lyrics': [
              {'Text': '第一句', 'Start': 25000000},
              {'Text': '', 'Start': 35000000},
              {'Text': '第二句', 'Start': 50000000, 'End': 60000000},
            ]
          })),
          200,
          headers: {'content-type': 'application/json'});
    }));
    addTearDown(api.dispose);
    api.restoreSession(
        serverUrl: 'https://example.org/jf',
        savedToken: 'token',
        savedUserId: 'id',
        savedUsername: 'tester');
    final lines = await api.fetchMusicLyrics('song');
    expect(lines.first.text, '第一句');
    expect(lines.first.start, const Duration(milliseconds: 2500));
    expect(MusicLyricLine.activeIndex(lines, const Duration(seconds: 3)), 0);
    expect(MusicLyricLine.activeIndex(lines, const Duration(seconds: 4)), -1);
    expect(MusicLyricLine.activeIndex(lines, const Duration(seconds: 5)), 2);
    expect(MusicLyricLine.activeIndex(lines, const Duration(seconds: 6)), -1);
  });

  test(
      'supports untimed and track-wrapped payloads; distinguishes missing and denied',
      () async {
    final lines = MusicLyricLine.parse({
      'tracks': [
        {
          'lyrics': [
            {'text': 'Untimed lyric'},
          ]
        },
      ]
    });
    expect(lines.single.text, 'Untimed lyric');
    expect(MusicLyricLine.activeIndex(lines, const Duration(seconds: 42)), -1);
    final api = JellyfinApi(
        client: MockClient((request) async => http.Response(
            '', request.url.pathSegments[1] == 'missing' ? 404 : 403)));
    addTearDown(api.dispose);
    api.restoreSession(
        serverUrl: 'https://example.org',
        savedToken: 'token',
        savedUserId: 'id',
        savedUsername: 'tester');
    expect(await api.fetchMusicLyrics('missing'), isEmpty);
    await expectLater(
        api.fetchMusicLyrics('denied'),
        throwsA(isA<JellyfinApiException>()
            .having((e) => e.statusCode, 'status', 403)));
  });
}

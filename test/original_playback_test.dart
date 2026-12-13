import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_playback_session.dart';

const movie = JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie');

void main() {
  test(
      'strict negotiation refuses both server conversions and ignores leaked URLs',
      () async {
    var includeDirect = true;
    var backendError = false;
    var requests = 0;
    final api = JellyfinApi(client: MockClient((request) async {
      requests++;
      expect(request.url.path, '/jf/Items/movie/PlaybackInfo');
      final body = jsonDecode(request.body) as Map;
      expect(body['EnableDirectPlay'], true);
      expect(body['EnableDirectStream'], false);
      expect(body['EnableTranscoding'], false);
      return http.Response(
          jsonEncode(backendError
              ? {'ErrorCode': 'NoCompatibleStream'}
              : {
                  'PlaySessionId': 'play',
                  'MediaSources': [
                    {
                      'Id': 'remux',
                      'SupportsDirectStream': true,
                      'TranscodingUrl': '/Videos/movie/master.m3u8',
                    },
                    if (includeDirect)
                      {
                        'Id': 'original',
                        'SupportsDirectPlay': true,
                        'TranscodingUrl': 'https://bad.example/leaked.m3u8',
                      },
                  ],
                }),
          200);
    }))
      ..restoreSession(
        serverUrl: 'https://example.test/jf',
        savedToken: 'token',
        savedUserId: 'user',
        savedUsername: 'User',
      );
    addTearDown(api.dispose);

    final sources = await api.negotiateSources(movie, directPlayOnly: true);
    expect(sources.map((p) => p.mediaSourceId), ['original']);
    expect(sources.single.directUrl?.queryParameters['static'], 'true');
    expect(sources.single.canFallback, false);
    expect(sources.single.transcodeUrl, null);
    final explanatoryFailure = throwsA(isA<JellyfinApiException>()
        .having((e) => e.toString(), 'reason', contains('没有返回可直放')));
    includeDirect = false;
    await expectLater(
        api.negotiateSources(movie, directPlayOnly: true), explanatoryFailure);
    backendError = true;
    await expectLater(
        api.negotiateSources(movie, directPlayOnly: true), explanatoryFailure);
    await expectLater(
      api.negotiateSources(movie,
          directPlayOnly: true, forceVideoTranscode: true),
      throwsArgumentError,
    );
    expect(requests, 3);
  });

  test('session enforces original-only even if negotiation offers a fallback',
      () async {
    final transcode = PlaybackPlan(
      item: movie,
      mediaSourceId: 'server',
      transcodeUrl: Uri.parse('https://example.test/master.m3u8'),
    );
    final direct = PlaybackPlan(
      item: movie,
      mediaSourceId: 'original',
      supportsDirectPlay: true,
      directUrl: Uri.parse('https://example.test/original'),
      transcodeUrl: transcode.transcodeUrl,
    );
    final s = VideoPlaybackSession(
      initialItem: movie,
      refresh: (item) async => item,
      negotiate: (_) async => [transcode, direct],
      readPosition: () => Duration.zero,
      directPlayOnly: true,
    );
    await s.start(
        configure: () async {},
        open: ({resumeOverride}) async {
          expect(s.sources, [direct]);
          expect(s.replacePlan(direct, transcode), false);
          expect(() => s.beginOpen(forceTranscode: true), throwsStateError);
          final attempt = s.beginOpen(forceTranscode: false)!;
          expect(attempt.target, direct.directUrl);
          expect(s.usingTranscode, false);
        });
    var opened = false;
    await s.switchSource(transcode,
        stopPrevious: (_, __) async {},
        didSelect: () {},
        open: ({resumeOverride}) async => opened = true);
    expect(opened, false);
  });
}

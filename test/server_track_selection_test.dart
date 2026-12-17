import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

const item = JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie');

void main() {
  test(
    'server track selection pins source, passes both indices and allows copy',
    () async {
      final api = JellyfinApi(
        deviceId: 'desk',
        client: MockClient((req) async {
          if (req.url.path.endsWith('AuthenticateByName')) {
            return http.Response(
              jsonEncode({
                'AccessToken': 'test',
                'User': {'Id': 'u'},
              }),
              200,
            );
          }
          expect(req.url.queryParameters['StartTimeTicks'], '420000000');
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['MediaSourceId'], 'v2');
          expect(body['AudioStreamIndex'], 3);
          expect(body['SubtitleStreamIndex'], -1);
          expect(body['EnableDirectPlay'], false);
          expect(body['EnableDirectStream'], false);
          expect(body['AllowVideoStreamCopy'], true);
          expect(body['MaxStreamingBitrate'], 12000000);
          return http.Response(
            jsonEncode({
              'PlaySessionId': 'replacement',
              'MediaSources': [
                {'Id': 'v1', 'TranscodingUrl': '/videos/movie/master.m3u8'},
                {
                  'Id': 'v2',
                  'SupportsDirectPlay': true,
                  'TranscodingUrl':
                      '/videos/movie/master.m3u8?AudioStreamIndex=3',
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(api.dispose);
      api.setServer('https://example.test/jf');
      await api.login('name', 'password');
      final plans = await api.negotiateSources(
        item,
        mediaSourceId: 'v2',
        audioStreamIndex: 3,
        subtitleStreamIndex: -1,
        startAt: const Duration(seconds: 42),
        serverPathOnly: true,
        maxStreamingBitrate: 12000000,
      );
      final plan = plans.single;
      expect(plan.mediaSourceId, 'v2');
      expect(plan.transcodeFirst, true);
      expect(plan.playSessionId, 'replacement');
      expect(plan.activeServerAudioIndex, 3);
      expect(plan.activeServerSubtitleIndex, -1);
      expect(plan.honorsServerTracks(audio: 3, subtitle: -1), true);
      expect(plan.honorsServerTracks(audio: 5, subtitle: -1), false);
    },
  );

  test('refuses track selection without media source id', () async {
    final api = JellyfinApi(deviceId: 'desk');
    addTearDown(api.dispose);
    await expectLater(
      api.negotiateSources(item, audioStreamIndex: 3),
      throwsArgumentError,
    );
  });

  test('server-negotiated text delivery can be applied locally', () {
    final plan = PlaybackPlan(
      item: item,
      mediaSourceId: 'v2',
      transcodeUrl: Uri.parse(
        'https://example.test/master.m3u8?audioStreamIndex=3',
      ),
      externalSubtitles: [
        ExternalSubtitle(
          label: 'English',
          index: 4,
          uri: Uri.parse('https://example.test/en.srt'),
        ),
      ],
    );
    expect(plan.honorsServerTracks(audio: 3, subtitle: 4), true);
    expect(plan.honorsServerTracks(audio: 3, subtitle: 5), false);
    final baked = PlaybackPlan(
      item: item,
      mediaSourceId: 'v2',
      transcodeUrl: Uri.parse(
        'https://example.test/master.m3u8?SubtitleStreamIndex=4',
      ),
    );
    expect(baked.honorsServerTracks(subtitle: 4), true);
    expect(baked.honorsServerTracks(subtitle: -1), false);
  });
}

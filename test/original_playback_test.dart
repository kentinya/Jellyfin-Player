import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/desktop_original_playback.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_playback_session.dart';

const movie = JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie');

void main() {
  test('desktop uses the generic original profile for video and audio', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final profile = body['DeviceProfile'] as Map<String, dynamic>;
      expect(body['EnableDirectPlay'], isTrue);
      expect(body['EnableDirectStream'], isFalse);
      expect(body['EnableTranscoding'], isFalse);
      expect(request.url.queryParameters.containsKey('MaxStreamingBitrate'), isFalse);
      expect(body.containsKey('MaxStreamingBitrate'), isFalse);
      expect(profile['MaxStreamingBitrate'], isNull);
      expect(profile['MaxStaticBitrate'], isNull);
      expect(profile['TranscodingProfiles'], isEmpty);
      expect(profile['CodecProfiles'], isEmpty);
      expect(profile['DirectPlayProfiles'], [
        {'Type': 'Video', 'Container': '', 'VideoCodec': '', 'AudioCodec': ''},
        {'Type': 'Audio', 'Container': '', 'AudioCodec': ''},
      ]);
      return http.Response(jsonEncode({
        'PlaySessionId': 'original',
        'MediaSources': [
          {
            'Id': 'original-source',
            'Container': 'mxf',
            'Bitrate': 460000000,
            'SupportsDirectPlay': true,
            'TranscodingUrl': '/Videos/movie/master.m3u8',
          },
        ],
      }), 200);
    }))
      ..restoreSession(
        serverUrl: 'https://example.test/jf',
        savedToken: 'token',
        savedUserId: 'user',
        savedUsername: 'User',
      );
    addTearDown(api.dispose);

    final video = (await negotiateDesktopOriginal(api, movie)).single;
    expect(video.directUrl?.path, '/jf/Videos/movie/stream');
    expect(video.directUrl?.queryParameters,
        {'static': 'true', 'mediaSourceId': 'original-source'});
    expect(video.bitrate, 460000000);
    expect(video.transcodeUrl, isNull);
    const song = JellyfinItem(id: 'song', name: 'Song', type: 'Audio');
    final audio = (await negotiateDesktopOriginal(api, song)).single;
    expect(audio.directUrl?.path, '/jf/Audio/song/stream');
    expect(audio.transcodeUrl, isNull);
  });

  for (final range in ['DOVIWithEL', 'DOVIWithELHDR10Plus']) {
    test('P7.6 negotiates $range when the server blocks transcoding', () async {
      final api = JellyfinApi(client: MockClient((request) async {
        final payload = jsonDecode(request.body) as Map;
        final profile = payload['DeviceProfile'] as Map;
        final hevc = (profile['CodecProfiles'] as List)
            .cast<Map>()
            .singleWhere((p) => p['Type'] == 'Video' && p['Codec'] == 'hevc');
        final rangeCheck = (hevc['Conditions'] as List)
            .cast<Map>()
            .singleWhere((p) => p['Property'] == 'VideoRangeType');
        final supported = (rangeCheck['Value'] as String).split('|');
        expect(supported, isNot(contains('DOVIInvalid')));
        return http.Response(
            jsonEncode({
              'PlaySessionId': 'p7',
              'MediaSources': [
                {
                  'Id': 'p7-original',
                  'Container': 'mkv',
                  'SupportsDirectPlay': payload['EnableDirectPlay'] == true &&
                      supported.contains(range),
                  'SupportsDirectStream': false,
                  'SupportsTranscoding': false,
                  'MediaStreams': [
                    {
                      'Type': 'Video',
                      'Codec': 'hevc',
                      'VideoRangeType': range,
                      'DvProfile': 7,
                      'DvLevel': 6,
                      'DvBlSignalCompatibilityId': 6,
                    }
                  ],
                }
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

      for (final strict in [false, true]) {
        final plans = await api.negotiateSources(movie, directPlayOnly: strict);
        final source = plans.single;
        expect(source.playMethod, 'DirectPlay');
        expect(source.directUrl?.queryParameters['static'], 'true');
        expect(source.transcodeUrl, isNull);
        expect(source.needsDolbyVisionDecodeRecovery, isTrue);
      }
    });
  }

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

  test(
      'smooth preference caps negotiation and cannot open a high bitrate static stream',
      () async {
    const cap = 12000000;
    var forced = false;
    var onlyUnknown = false;
    final api = JellyfinApi(client: MockClient((request) async {
      final payload = jsonDecode(request.body) as Map;
      expect(request.url.queryParameters['MaxStreamingBitrate'], '$cap');
      expect(payload['MaxStreamingBitrate'], cap);
      expect(payload['DeviceProfile']['MaxStreamingBitrate'], cap);
      expect(payload['DeviceProfile']['MaxStaticBitrate'], cap);
      expect(payload['EnableTranscoding'], true);
      expect(payload['EnableDirectPlay'], !forced);
      expect(payload['AllowVideoStreamCopy'], !forced);
      return http.Response(
          jsonEncode({
            'PlaySessionId': 'play',
            'MediaSources': [
              if (!onlyUnknown)
                {
                  'Id': 'high',
                  'Bitrate': 50000000,
                  'SupportsDirectPlay': true,
                  'TranscodingUrl': '/Videos/movie/master.m3u8?VideoCodec=h264',
                },
              if (!onlyUnknown && !forced)
                {
                  'Id': 'low',
                  'Bitrate': 8000000,
                  'SupportsDirectPlay': true,
                },
              {'Id': 'unknown', 'SupportsDirectPlay': true},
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

    final s = VideoPlaybackSession(
      initialItem: movie,
      refresh: (item) async => item,
      negotiate: (item) => api.negotiateSources(item, maxStreamingBitrate: cap),
      readPosition: () => Duration.zero,
    );
    await s.start(
        configure: () async {},
        open: ({resumeOverride}) async {
          expect(s.sources.map((p) => p.mediaSourceId), ['high', 'low']);
          expect(s.sources.first.directUrl, null);
          expect(s.sources.first.transcodeUrl, isNotNull);
          expect(s.beginOpen(forceTranscode: false)?.plan.mediaSourceId, 'low');
          expect(s.usingTranscode, false);
        });

    forced = true;
    final fallback = await api.negotiateSources(movie,
        maxStreamingBitrate: cap,
        forceVideoTranscode: true,
        startAt: const Duration(seconds: 20));
    expect(fallback.single.mediaSourceId, 'high');
    expect(fallback.single.transcodeFirst, true);

    forced = false;
    onlyUnknown = true;
    await expectLater(
      api.negotiateSources(movie, maxStreamingBitrate: cap),
      throwsA(isA<JellyfinApiException>()
          .having((e) => e.toString(), 'reason', contains('流畅优先'))),
    );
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

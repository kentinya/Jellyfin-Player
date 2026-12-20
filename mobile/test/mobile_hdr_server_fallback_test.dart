import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_server_fallback.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const item = JellyfinItem(
  id: 'hdr-item',
  name: 'HDR',
  type: 'Movie',
  playbackPositionTicks: 90000000,
);
const original = PlaybackPlan(
  item: item,
  mediaSourceId: 'picked',
  tracks: [MediaTrackInfo(type: 'Video', videoRangeType: 'HDR10')],
);
const encode =
    '/Videos/hdr-item/master.m3u8?VideoCodec=h264&AudioCodec=aac'
    '&AllowVideoStreamCopy=false&AllowAudioStreamCopy=false';

void main() {
  late List<Map<String, dynamic>> requests;
  late List<Uri> requestUris;
  setUp(() {
    requests = [];
    requestUris = [];
  });

  JellyfinApi server({
    String url = encode,
    String range = 'HDR10',
    String id = 'picked',
  }) {
    final api = JellyfinApi(
      client: MockClient((request) async {
        expect(request.url.path, '/Items/hdr-item/PlaybackInfo');
        requestUris.add(request.url);
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'MediaSources': [
              {
                'Id': id,
                'TranscodingSubProtocol': 'hls',
                'TranscodingUrl': url,
                'MediaStreams': [
                  {'Type': 'Video', 'VideoRangeType': range},
                ],
              },
            ],
          }),
          200,
        );
      }),
    );
    api.restoreSession(
      serverUrl: 'https://example.test',
      savedToken: 'token',
      savedUserId: 'user',
      savedUsername: 'viewer',
    );
    return api;
  }

  test(
    'one same-edition encode request keeps HLS on the original timeline',
    () async {
      final api = server();
      addTearDown(api.dispose);
      final result = await negotiateServerSdr(api, item, original: original);
      final body = requests.single;
      expect(body['MediaSourceId'], 'picked');
      expect(body['EnableDirectPlay'], false);
      expect(body['EnableDirectStream'], false);
      expect(body['EnableTranscoding'], true);
      expect(body['AllowVideoStreamCopy'], false);
      expect(body['AllowAudioStreamCopy'], false);
      expect(body['SubtitleStreamIndex'], -1);
      expect(result.engineStart, const Duration(seconds: 9));
      expect(result.timelineOffset, Duration.zero);
      expect(result.delivery, VideoDelivery.videoTranscode);
    },
  );

  test('the same opt-in helper also transcodes a known SDR edition', () async {
    final api = server(range: 'SDR');
    addTearDown(api.dispose);
    const sdr = PlaybackPlan(
      item: item,
      mediaSourceId: 'picked',
      tracks: [MediaTrackInfo(type: 'Video', videoRangeType: 'SDR')],
    );
    final result = await negotiateServerSdr(api, item, original: sdr);
    expect(result.delivery, VideoDelivery.videoTranscode);
    expect(requests.single['EnableTranscoding'], true);
  });

  test('an explicit current position replaces the saved position', () async {
    final api = server();
    addTearDown(api.dispose);
    const resume = Duration(seconds: 14);
    final result = await negotiateServerSdr(
      api,
      item,
      original: original,
      resumeAt: resume,
    );
    expect(requestUris.single.queryParameters['StartTimeTicks'], '140000000');
    expect(result.engineStart, resume);
  });

  test(
    'unknown video source or edition mismatch does not contact the server',
    () async {
      final api = server();
      addTearDown(api.dispose);
      await expectLater(
        negotiateServerSdr(api, item),
        throwsA(isA<JellyfinApiException>()),
      );
      await expectLater(
        negotiateServerSdr(
          api,
          item,
          original: original,
          expectedMediaSourceId: 'wrong',
        ),
        throwsA(isA<JellyfinApiException>()),
      );
      expect(requests, isEmpty);
    },
  );

  for (final (url, range, id) in [
    (
      encode.replaceAll('VideoCodec=h264', 'VideoCodec=copy'),
      'HDR10',
      'picked',
    ),
    (encode.replaceAll('&AllowVideoStreamCopy=false', ''), 'HDR10', 'picked'),
    ('$encode&videocodec=copy', 'HDR10', 'picked'),
    (encode, 'SDR', 'picked'),
    (encode, 'HDR10', 'another-edition'),
  ]) {
    test('rejects unproven HLS transcode: $url $range $id', () async {
      final api = server(url: url, range: range, id: id);
      addTearDown(api.dispose);
      await expectLater(
        negotiateServerSdr(api, item, original: original),
        throwsA(isA<JellyfinApiException>()),
      );
      expect(requests, hasLength(1));
    });
  }
}

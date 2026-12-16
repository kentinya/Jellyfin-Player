import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const _movie = JellyfinItem(
  id: 'movie',
  name: 'Example',
  type: 'Movie',
  playbackPositionTicks: 900000000,
  runTimeTicks: 72000000000,
);
final _direct = Uri.parse(
  'https://example.test/Videos/movie/stream?static=true',
);
const _resume = Duration(seconds: 90);

PlaybackPlan _plan(
  String id, {
  bool directPlay = false,
  bool directStream = false,
  int? bitrate,
  String? serverPath,
  String? protocol,
  List<MediaTrackInfo> tracks = const [],
}) => PlaybackPlan(
  item: _movie,
  mediaSourceId: id,
  supportsDirectPlay: directPlay,
  supportsDirectStream: directStream,
  directUrl: directPlay || directStream ? _direct : null,
  bitrate: bitrate,
  tracks: tracks,
  transcodeProtocol: protocol,
  transcodeUrl: serverPath == null
      ? null
      : Uri.parse('https://example.test/Videos/movie/$serverPath'),
);

void main() {
  test('strict originality will not open a static DirectStream or encode', () {
    expect(
      () => selectMobileSource([
        _plan(
          'copy-flag-only',
          directStream: true,
          serverPath: 'master.m3u8?VideoCodec=copy&AudioCodec=copy',
        ),
      ], mode: MobileSourceMode.originalOnly),
      throwsA(isA<JellyfinApiException>()),
    );
    expect(
      () => selectMobileSource([
        _plan('copy-flag-only', directStream: true),
      ], mode: MobileSourceMode.originalPreferred),
      throwsA(isA<JellyfinApiException>()),
    );
  });

  test(
    'original mode prefers actual direct play over earlier server streams',
    () {
      final source = selectMobileSource([
        _plan(
          'server',
          serverPath: 'master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false',
        ),
        _plan('original', directPlay: true),
      ], mode: MobileSourceMode.originalPreferred);
      expect(source.plan.mediaSourceId, 'original');
      expect(source.url, _direct);
      expect(source.reportMethod, 'DirectPlay');
      expect(source.delivery, VideoDelivery.directPlay);
      expect(source.engineStart, _resume);
      expect(source.timelineOffset, Duration.zero);
      expect(source.sourceCount, 2);
      expect(source.canUseOriginalTimelineFeatures, isTrue);
    },
  );

  test('remux is preferred over encode and keeps HLS on its full timeline', () {
    final source = selectMobileSource([
      _plan(
        'encode',
        serverPath: 'master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false',
      ),
      _plan(
        'remux',
        directStream: true,
        serverPath:
            'master.m3u8?VideoCodec=copy&AudioCodec=copy'
            '&StartTimeTicks=900000000&starttimeticks=900000000&foo=a&foo=b',
      ),
    ], mode: MobileSourceMode.originalPreferred);
    expect(source.plan.mediaSourceId, 'remux');
    expect(source.delivery, VideoDelivery.remux);
    expect(source.reportMethod, 'Transcode');
    expect(
      source.url.queryParametersAll.keys.any(
        (k) => k.toLowerCase() == 'starttimeticks',
      ),
      isFalse,
    );
    expect(source.url.queryParametersAll['foo'], ['a', 'b']);
    expect(source.engineStart, _resume);
    expect(source.timelineOffset, Duration.zero);
    expect(
      source.reportPosition(const Duration(seconds: 91)),
      const Duration(seconds: 91),
    );
    expect(source.canUseOriginalTimelineFeatures, isFalse);
  });

  test(
    'progressive audio transcode resumes once and reports absolute time',
    () {
      final source = selectMobileSource([
        _plan(
          'audio-transcode',
          protocol: 'http',
          serverPath:
              'stream.mp4?VideoCodec=copy&AudioCodec=aac'
              '&AllowAudioStreamCopy=false&starttimeticks=12'
              '&TranscodeReasons=AudioCodecNotSupported',
        ),
      ], mode: MobileSourceMode.originalPreferred);
      expect(source.delivery, VideoDelivery.audioTranscode);
      expect(source.deliveryReasons, ['音频编码不受支持']);
      expect(source.url.queryParameters['StartTimeTicks'], '900000000');
      expect(source.url.queryParameters['starttimeticks'], isNull);
      expect(source.engineStart, Duration.zero);
      expect(source.timelineOffset, _resume);
      expect(
        source.reportPosition(const Duration(seconds: 7)),
        const Duration(seconds: 97),
      );
    },
  );

  test('known HDR originals and unconfirmed HDR copies are not advertised', () {
    const hdr = MediaTrackInfo(type: 'Video', videoRangeType: 'HDR10');
    expect(
      () => selectMobileSource([
        _plan(
          'hdr',
          directPlay: true,
          tracks: [hdr],
          serverPath: 'master.m3u8?VideoCodec=copy&AudioCodec=copy',
        ),
      ], mode: MobileSourceMode.originalPreferred),
      throwsA(isA<JellyfinApiException>()),
    );
  });

  test(
    'smooth honors the bounded static budget even with mixed candidates',
    () {
      final source = selectMobileSource([
        _plan('unknown-rate', directPlay: true),
        _plan('over-budget', directPlay: true, bitrate: 12000001),
        _plan('at-budget', directPlay: true, bitrate: 12000000),
      ], mode: MobileSourceMode.smooth);
      expect(source.plan.mediaSourceId, 'at-budget');
    },
  );

  test(
    'negotiation keeps strict default and sends cap only for smooth',
    () async {
      final requests = <http.Request>[];
      final api =
          JellyfinApi(
            client: MockClient((request) async {
              requests.add(request);
              return http.Response(
                jsonEncode({
                  'PlaySessionId': 'session',
                  'MediaSources': [
                    {
                      'Id': 'sd',
                      'SupportsDirectPlay': true,
                      'Bitrate': 2000000,
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }),
          )..restoreSession(
            serverUrl: 'https://example.test/jf',
            savedToken: 'token',
            savedUserId: 'viewer',
            savedUsername: 'viewer',
          );
      addTearDown(api.dispose);
      await negotiateMobileSource(api, _movie);
      await negotiateMobileSource(api, _movie, mode: MobileSourceMode.smooth);
      final strict = jsonDecode(requests.first.body) as Map<String, dynamic>;
      final smooth = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(strict['EnableTranscoding'], isFalse);
      expect(strict['EnableDirectStream'], isFalse);
      expect(strict['DeviceProfile']['TranscodingProfiles'], isEmpty);
      expect(smooth['EnableTranscoding'], isTrue);
      expect(smooth['AllowVideoStreamCopy'], isTrue);
      expect(smooth['MaxStreamingBitrate'], 12000000);
      expect(smooth['DeviceProfile']['MaxStreamingBitrate'], 12000000);
      expect(
        requests.last.url.queryParameters['MaxStreamingBitrate'],
        '12000000',
      );
      expect(requests.last.url.queryParameters['StartTimeTicks'], '900000000');
    },
  );
}

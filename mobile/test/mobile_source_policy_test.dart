import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const _movie = JellyfinItem(
  id: 'movie',
  name: 'Example',
  type: 'Movie',
  playbackPositionTicks: 900000000,
  runTimeTicks: 72000000000,
);
JellyfinApi _negotiator(
  List<Map<String, dynamic>> requests,
  List<Map<String, Object?>> Function(Map<String, dynamic>) reply,
) =>
    JellyfinApi(
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        return http.Response(
          jsonEncode({'MediaSources': reply(body)}),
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

void main() {
  test('ordinary playback locks HDR original before checking either engine',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (_) => [
              {
                'Id': 'hdr-edition',
                'Container': 'mkv',
                'SupportsDirectPlay': true,
                'MediaStreams': [
                  {'Type': 'Video', 'Codec': 'hevc', 'VideoRangeType': 'HDR10'},
                ],
              },
            ]);
    addTearDown(api.dispose);
    final original = await negotiateMobileOriginal(api, _movie,
        mediaSourceId: 'hdr-edition', resumeAt: const Duration(seconds: 12));
    expect(original.delivery, VideoDelivery.directPlay);
    expect(original.plan.isHdr, isTrue);
    expect(original.hdrRoute, isNull);
    expect(original.resume, const Duration(seconds: 12));
    final output = original.withHdrRoute(const MobileHdrRoute(
        MobileHdrSourceKind.hdr10, MobileHdrFormat.sdrBase,
        toneMapToSdr: true));
    expect(identical(output.plan, original.plan), isTrue);
    expect(output.url, original.url);
    expect(output.engineStart, original.engineStart);
    expect(requests.single['MediaSourceId'], 'hdr-edition');
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(requests.single['EnableDirectStream'], isFalse);
  });

  test('P10 compatible bases depend on compatibility metadata, not PQ alone',
      () {
    MediaTrackInfo track(int? compatibility, String range, String transfer) =>
        MediaTrackInfo(
            type: 'Video',
            codec: 'av1',
            profile: 'Main',
            bitDepth: 10,
            width: 3840,
            height: 1920,
            frameRate: 23.976,
            dolbyVisionProfile: 10,
            dvBlSignalCompatibilityId: compatibility,
            videoRangeType: range,
            colorTransfer: transfer,
            colorPrimaries: 'bt2020');
    final nativeOnly = hdrSourceKind(track(0, 'DOVI', 'smpte2084'));
    expect(nativeOnly, MobileHdrSourceKind.dv100);
    expect(hdrOutputOrder(nativeOnly), [MobileHdrFormat.dolby10]);
    expect(mobileAv1Dolby10Base(hdrSourceKind(track(1, 'DOVI', 'smpte2084'))),
        MobileHdrFormat.hdr10);
    expect(hdrSourceKind(track(1, 'DOVIWithHDR10Plus', 'smpte2084')),
        MobileHdrSourceKind.dv101);
    expect(hdrSourceKind(track(4, 'DOVIWithHDR10Plus', 'smpte2084')), isNull);
    expect(
        hdrSourceKind(track(1, 'DOVIWithHDR10Plus', 'arib-std-b67')), isNull);
    expect(
        mobileAv1Dolby10Base(
            hdrSourceKind(track(null, 'DOVIWithHLG', 'arib-std-b67'))),
        MobileHdrFormat.hlg);
    expect(hdrSourceKind(track(4, 'DOVIWithHDR10', 'smpte2084')), isNull);
    expect(hdrSourceKind(track(9, 'DOVI', 'smpte2084')), isNull);
  });

  test('original attempt lets Jellyfin offer uncommon container and audio',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (body) => [
              {
                'Id': 'legacy-avi',
                'Container': 'avi',
                'SupportsDirectPlay': true,
                'DefaultAudioStreamIndex': 1,
                'MediaStreams': [
                  {'Type': 'Video', 'Codec': 'h264', 'VideoRangeType': 'SDR'},
                  {'Type': 'Audio', 'Codec': 'wmav2', 'Index': 1},
                ],
              }
            ]);
    final source = await negotiateMobileOriginal(api, _movie);
    final profile =
        requests.single['DeviceProfile']['DirectPlayProfiles'][0] as Map;
    expect(profile['Container'], '');
    expect(profile['AudioCodec'], '');
    expect(profile['VideoCodec'], '');
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.url.host, 'example.test');
    expect(source.url.queryParameters['static'], 'true');
  });

  for (final (range, videoCodec, audioCodec) in [
    ('HDR10', 'h264', 'aac'),
    ('SDR', 'copy', 'aac'),
  ]) {
    test('rejects a server-only $range stream without another request',
        () async {
      final requests = <Map<String, dynamic>>[];
      final api = _negotiator(
          requests,
          (_) => [
                {
                  'Id': 'server-only',
                  'SupportsDirectPlay': false,
                  'SupportsDirectStream': true,
                  'TranscodingSubProtocol': 'hls',
                  'TranscodingUrl':
                      '/Videos/movie/master.m3u8?VideoCodec=$videoCodec&AudioCodec=$audioCodec',
                  'MediaStreams': [
                    {'Type': 'Video', 'Codec': 'hevc', 'VideoRangeType': range},
                    {'Type': 'Subtitle', 'Codec': 'pgssub', 'IsDefault': true},
                  ],
                }
              ]);
      addTearDown(api.dispose);
      await expectLater(
          negotiateMobileOriginal(api, _movie),
          throwsA(
            isA<JellyfinNoPlaybackPath>()
                .having((error) => error.message, 'message', '服务器未提供原片直连地址'),
          ));
      expect(requests.single['EnableTranscoding'], isFalse);
      expect(requests.single['EnableDirectStream'], isFalse);
    });
  }

  test('audio-only TS does not start in the video player', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (_) => [
              {
                'Id': 'audio-only',
                'Container': 'ts',
                'SupportsDirectPlay': true,
                'MediaStreams': [
                  {'Type': 'Audio', 'Codec': 'aac'}
                ],
              }
            ]);
    addTearDown(api.dispose);
    await expectLater(
        negotiateMobileOriginal(api, _movie),
        throwsA(
          isA<JellyfinApiException>()
              .having((error) => error.message, 'message', '原片未报告视频轨。'),
        ));
    expect(requests.single['EnableTranscoding'], isFalse);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const item = JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie');

VideoDelivery negotiated(String query, {bool forced = false}) =>
    ServerVideoDelivery(Uri.parse('https://example.test/master.m3u8?$query'))
        .classify(requestedVideoEncode: forced);

void main() {
  test('the displayed path reflects the selected URL, not an unused fallback',
      () {
    final plan = PlaybackPlan(
      item: item,
      mediaSourceId: 'source',
      directUrl: Uri.parse('https://example.test/original'),
      transcodeUrl: Uri.parse(
        'https://example.test/master.m3u8?VideoCodec=copy&AudioCodec=copy',
      ),
      supportsDirectPlay: true,
    );
    expect(plan.videoDelivery(serverPath: false), VideoDelivery.directPlay);
    expect(plan.videoDelivery(serverPath: true), VideoDelivery.remux);
    expect(plan.playMethod, 'DirectPlay');
  });

  test('copy permission is not evidence of remux or unchanged video', () {
    expect(
      negotiated('VideoCodec=hevc&AudioCodec=aac&AllowVideoStreamCopy=true'),
      VideoDelivery.unknownTranscode,
    );
    expect(negotiated('VideoCodec=hevc', forced: true),
        VideoDelivery.videoTranscode);
    expect(
      negotiated('videocodec=COPY&AudioCodec=aac&AllowAudioStreamCopy=false'),
      VideoDelivery.audioTranscode,
    );
    expect(negotiated('VideoCodec=copy&AllowVideoStreamCopy=false'),
        VideoDelivery.unknownTranscode);
  });

  test('reads only reason codes, keeping unknown server codes and no URL data',
      () {
    final data = ServerVideoDelivery(Uri.parse(
      'https://example.test/master.m3u8?api_key=hidden'
      '&TranscodeReasons=AudioCodecNotSupported,FutureReason,AudioCodecNotSupported'
      '&transcodereasons=None,https%3A%2F%2Fexample.test%2Fprivate',
    ));
    expect(data.reasons, ['音频编码不受支持', 'FutureReason']);
  });

  test('live server evidence distinguishes remux, audio and video encode', () {
    LiveVideoDelivery? mode(bool video, bool audio) =>
        LiveVideoDelivery.fromTranscodingInfo({
          'IsVideoDirect': video,
          'IsAudioDirect': audio,
          'TranscodeReasons': ['ContainerNotSupported'],
        });
    expect(mode(true, true)?.mode, VideoDelivery.remux);
    expect(mode(true, false)?.mode, VideoDelivery.audioTranscode);
    expect(mode(false, true)?.mode, VideoDelivery.videoTranscode);
    expect(mode(true, false)?.reasons, ['封装格式不受支持']);
    expect(
        LiveVideoDelivery.fromTranscodingInfo({'IsVideoDirect': true}), null);
  });

  test('live lookup accepts only the current account, device, item and source',
      () async {
    Map<String, dynamic> session({
      String user = 'account',
      String device = 'device',
      String id = 'movie',
      String source = 'source',
      String sessionId = 'play',
      bool videoDirect = false,
    }) =>
        {
          'DeviceId': device,
          'UserId': user,
          'NowPlayingItem': {'Id': id},
          'PlayState': {
            'MediaSourceId': source,
            'PlaySessionId': sessionId,
            'PlayMethod': 'Transcode',
          },
          'TranscodingInfo': {
            'IsVideoDirect': videoDirect,
            'IsAudioDirect': false,
            'TranscodeReasons': ['AudioCodecNotSupported'],
          },
        };
    var matched = true;
    final client = MockClient((request) async {
      expect(request.url.path, '/jellyfin/Sessions');
      expect(request.url.queryParameters['DeviceId'], 'device');
      expect(request.followRedirects, isFalse);
      return http.Response(
          jsonEncode([
            session(user: 'other'),
            session(device: 'other'),
            session(id: 'other'),
            session(source: 'other'),
            session(sessionId: 'previous'),
            if (matched) session(videoDirect: true),
          ]),
          200);
    });
    final api = JellyfinApi(client: client, deviceId: 'device')
      ..restoreSession(
        serverUrl: 'https://example.test/jellyfin',
        savedToken: 'token',
        savedUserId: 'account',
        savedUsername: 'User',
      );
    addTearDown(api.dispose);
    const plan = PlaybackPlan(
        item: item, mediaSourceId: 'source', playSessionId: 'play');
    final result = await api.activeVideoDelivery(plan);
    expect(result?.mode, VideoDelivery.audioTranscode);
    expect(result?.reasons, ['音频编码不受支持']);
    matched = false;
    expect(await api.activeVideoDelivery(plan), null);
  });
}

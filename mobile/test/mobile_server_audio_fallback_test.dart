import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_server_audio_fallback.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const item = JellyfinItem(id: 'item', name: 'Example', type: 'Movie');
const copy =
    '/Videos/item/master.m3u8?VideoCodec=copy&AllowVideoStreamCopy=true'
    '&AudioCodec=aac&AllowAudioStreamCopy=false';
const route = MobileHdrRoute(
  MobileHdrSourceKind.dv81,
  MobileHdrFormat.hdr10,
  media3Hdr10Base: true,
);

Map<String, dynamic> metadata(bool hdr) => {
  'Type': 'Video',
  'Codec': 'hevc',
  'Profile': 'Main 10',
  'Width': 3840,
  'Height': 2160,
  'AverageFrameRate': 23.976,
  'BitDepth': 10,
  if (hdr) ...{
    'VideoRangeType': 'DOVIWithHDR10',
    'ColorTransfer': 'smpte2084',
    'ColorPrimaries': 'bt2020',
    'DvProfile': 8,
    'DvBlSignalCompatibilityId': 1,
    'BlPresentFlag': 1,
  } else
    'VideoRangeType': 'SDR',
};

PlaybackPlan original(bool hdr) => PlaybackPlan(
  item: item,
  mediaSourceId: 'edition',
  tracks: [MediaTrackInfo.fromJson(metadata(hdr))],
);

void main() {
  late List<Map<String, dynamic>> requests;
  late List<Uri> requestUris;
  setUp(() { requests = []; requestUris = []; });

  JellyfinApi server({bool hdr = false, String path = copy, String id = 'edition'}) =>
      JellyfinApi(client: MockClient((req) async {
        requests.add(jsonDecode(req.body) as Map<String, dynamic>);
        requestUris.add(req.url);
        return http.Response(jsonEncode({
          'MediaSources': [{
            'Id': id,
            'Container': 'mkv',
            'TranscodingUrl': path,
            'TranscodingSubProtocol': 'hls',
            'MediaStreams': [metadata(hdr)],
          }],
        }), 200);
      }))..restoreSession(
        serverUrl: 'https://example.test',
        savedToken: 'token',
        savedUserId: 'user',
        savedUsername: 'viewer',
      );

  for (final hdr in [false, true]) {
    test('one same-edition audio-only HLS retains timeline (HDR=$hdr)', () async {
      final api = server(hdr: hdr);
      addTearDown(api.dispose);
      const position = Duration(seconds: 22);
      final result = (await negotiateServerAudioFallback(api, item,
          original: original(hdr), route: hdr ? route : null,
          resumeAt: position))!;
      expect(result.delivery, VideoDelivery.audioTranscode);
      expect(result.engineStart, position);
      expect(result.timelineOffset, Duration.zero);
      expect(result.plan.isHdr, hdr);
      if (hdr) {
        expect(result.hdrRoute?.output, MobileHdrFormat.hdr10);
        expect(result.hdrRoute?.media3Hdr10Base, false);
      }
      expect(requests.single['MediaSourceId'], 'edition');
      expect(requests.single['SubtitleStreamIndex'], -1);
      expect(requests.single['AllowVideoStreamCopy'], true);
      expect(requests.single['AllowAudioStreamCopy'], false);
      expect(requestUris.single.queryParameters['StartTimeTicks'], '220000000');
    });
  }

  for (final invalid in [
    copy.replaceFirst('VideoCodec=copy', 'VideoCodec=hevc'),
    copy.replaceFirst('&AllowVideoStreamCopy=true', ''),
    copy.replaceFirst('AudioCodec=aac', 'AudioCodec=copy'),
    copy.replaceFirst('AllowAudioStreamCopy=false', 'AllowAudioStreamCopy=true'),
    '$copy&VideoCodec=h264',
  ]) {
    test('never marks ambiguous encode/remux as video copy: $invalid', () async {
      final api = server(path: invalid);
      addTearDown(api.dispose);
      expect(await negotiateServerAudioFallback(api, item, original: original(false)), isNull);
      expect(requests, hasLength(1));
    });
  }

  test('never returns an alternate edition', () async {
    final api = server(id: 'other');
    addTearDown(api.dispose);
    expect(await negotiateServerAudioFallback(api, item, original: original(false)), isNull);
    expect(requests, hasLength(1));
  });

  test('unknown HDR route never contacts server', () async {
    final api = server(hdr: true);
    addTearDown(api.dispose);
    expect(await negotiateServerAudioFallback(api, item, original: original(true)), isNull);
    expect(requests, isEmpty);
  });
}

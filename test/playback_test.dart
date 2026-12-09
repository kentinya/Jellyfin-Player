import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('refresh playback item reads current user progress before negotiation', () async {
    final api = JellyfinApi(deviceId: 'resume', client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'secret','User':{'Id':'u'}}), 200);
      }
      expect(request.url.queryParameters['EnableUserData'], 'true');
      return http.Response(jsonEncode({'Id':'movie','Type':'Movie','Name':'Test',
        'RunTimeTicks': 36000000000, 'UserData': {'PlaybackPositionTicks': 1230000000}}), 200);
    }));
    api.setServer('https://example.test');
    await api.login('user', 'pw');
    const old = JellyfinItem(id:'movie', name:'Test', type:'Movie');
    final latest = await api.refreshPlaybackItem(old);
    expect(latest.resumeAt, const Duration(seconds: 123));
    api.dispose();
  });

  test('PlaybackInfo negotiation preserves reverse-proxy prefix and session', () async {
    final requests = <http.Request>[];
    final api = JellyfinApi(deviceId: 'test-device', client: MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'secret','User':{'Id':'user-id'}}), 200);
      }
      if (request.url.path.endsWith('PlaybackInfo')) {
        return http.Response(jsonEncode({
          'PlaySessionId': 'play-session',
          'MediaSources': [{
            'Id':'media-id', 'SupportsDirectPlay':true,
            'TranscodingUrl':'/Videos/video-id/master.m3u8?foo=bar',
          }],
        }), 200);
      }
      return http.Response('', 204);
    }));
    api.setServer('https://example.org/jellyfin');
    await api.login('user','password');
    final item = JellyfinItem.fromJson({'Id':'video-id','Name':'Test','Type':'Movie'});
    final plan = await api.negotiatePlayback(item);
    expect(plan.mediaSourceId, 'media-id');
    expect(plan.playSessionId, 'play-session');
    expect(plan.canFallback, isTrue);
    expect(plan.playMethod, 'DirectPlay');
    expect(plan.directUrl!.path, '/jellyfin/Videos/video-id/stream');
    expect(plan.transcodeUrl!.path, '/jellyfin/Videos/video-id/master.m3u8');
    await api.reportPlayback('start', plan, position: const Duration(seconds: 7));
    await api.reportPlayback('progress', plan, position: const Duration(seconds: 8), paused: true);
    await api.reportPlayback('stopped', plan, position: const Duration(seconds: 9));
    expect(requests.length, 5);
    final negotiation = jsonDecode(requests[1].body) as Map<String, dynamic>;
    final profile = negotiation['DeviceProfile'] as Map<String, dynamic>;
    expect(negotiation['EnableDirectPlay'], true);
    expect(negotiation['EnableDirectStream'], true);
    expect(negotiation['AllowVideoStreamCopy'], true);
    expect(profile['MaxStreamingBitrate'], 200000000);
    final videoProfile = (profile['DirectPlayProfiles'] as List)
        .cast<Map<String, dynamic>>().firstWhere((p) => p['Type'] == 'Video');
    expect(videoProfile['VideoCodec'], contains('hevc'));
    final start = jsonDecode(requests[2].body) as Map<String, dynamic>;
    final progress = jsonDecode(requests[3].body) as Map<String, dynamic>;
    expect(start['PlaySessionId'], 'play-session');
    expect(progress['PositionTicks'], 80000000);
    expect(progress['IsPaused'], true);
    api.dispose();
  });

  test('DirectStream is reported separately and resume ticks reach PlaybackInfo', () async {
    final requests = <http.Request>[];
    final api = JellyfinApi(deviceId: 'direct-stream', client: MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken': 'token', 'User': {'Id': 'user'}}), 200);
      }
      if (request.url.path.endsWith('PlaybackInfo')) {
        return http.Response(jsonEncode({'MediaSources': [{
          'Id': 'source', 'SupportsDirectPlay': false,
          'SupportsDirectStream': true,
          'TranscodingUrl': '/Videos/movie/master.m3u8',
        }]}), 200);
      }
      return http.Response('', 204);
    }));
    api.setServer('https://example.test');
    await api.login('user', 'password');
    final item = JellyfinItem(id: 'movie', name: 'Movie', type: 'Movie',
      playbackPositionTicks: 90000000, runTimeTicks: 36000000000);
    final plan = await api.negotiatePlayback(item);
    final request = requests.firstWhere((r) => r.url.path.endsWith('PlaybackInfo'));
    expect(request.url.queryParameters['StartTimeTicks'], '90000000');
    expect(plan.playMethod, 'DirectStream');
    expect(plan.preferredUrl.path, '/Videos/movie/stream');
    api.dispose();
  });

  test('media stream metadata identifies HDR and preserves channel details', () {
    final video = MediaTrackInfo.fromJson({
      'Type': 'Video', 'Codec': 'hevc', 'Profile': 'Main 10',
      'ColorTransfer': 'smpte2084', 'ColorPrimaries': 'bt2020',
      'VideoRange': 'HDR', 'Width': 3840, 'Height': 2160,
      'AverageFrameRate': 23.976,
    });
    expect(video.isHdr, isTrue);
    expect(video.hdrLabel, 'HDR');
    expect(video.width, 3840);
    expect(video.height, 2160);
    final audio = MediaTrackInfo.fromJson({
      'Type': 'Audio', 'Channels': 8, 'ChannelLayout': '7.1',
      'SampleRate': 48000, 'Codec': 'truehd',
    });
    expect(audio.channelCount, 8);
    expect(audio.channelLayout, '7.1');
    expect(audio.sampleRate, 48000);
  });

  test('reject unexpected cross-origin playback URL', () async {
    final api = JellyfinApi(deviceId: 'test-device', client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'secret','User':{'Id':'id'}}), 200);
      }
      return http.Response(jsonEncode({'MediaSources': [{
        'Id':'media','SupportsDirectPlay':true,
        'TranscodingUrl':'https://evil.example/stream.m3u8',
      }]}), 200);
    }));
    api.setServer('https://example.org');
    await api.login('user','password');
    final item = JellyfinItem.fromJson({'Id':'video','Name':'Test','Type':'Movie'});
    expect(() => api.negotiatePlayback(item), throwsA(isA<JellyfinApiException>()));
    api.dispose();
  });
}

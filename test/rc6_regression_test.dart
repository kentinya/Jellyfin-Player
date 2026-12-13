import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('HEVC device profile explicitly accepts DV P8.1 HDR10-compatible ranges', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'token','User':{'Id':'u'}}), 200);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final profile = body['DeviceProfile'] as Map<String, dynamic>;
      final hevc = (profile['CodecProfiles'] as List<dynamic>)
        .cast<Map<String, dynamic>>().singleWhere((p) => p['Codec'] == 'hevc');
      final condition = (hevc['Conditions'] as List<dynamic>)
        .cast<Map<String, dynamic>>().singleWhere((c) => c['Property'] == 'VideoRangeType');
      final supported = (condition['Value'] as String).split('|');
      expect(supported, contains('DOVIWithHDR10'));
      expect(supported, contains('DOVIWithHDR10Plus'));
      expect(supported, contains('HDR10'));
      // P7 enhancement-layer ranges are now covered separately. Keep
      // rejecting malformed Dolby Vision ranges in the advertised profile.
      expect(supported, isNot(contains('DOVIInvalid')));
      final profiles = (profile['CodecProfiles'] as List<dynamic>).cast<Map<String, dynamic>>();
      final hevcConditions = (hevc['Conditions'] as List<dynamic>).cast<Map<String, dynamic>>();
      final videoProfiles = hevcConditions.singleWhere((c) => c['Property'] == 'VideoProfile');
      expect((videoProfiles['Value'] as String).split('|'), contains('main 10'));
      final audioProfile = profiles.singleWhere((p) => p['Type'] == 'VideoAudio');
      final channelLimit = (audioProfile['Conditions'] as List<dynamic>)
        .cast<Map<String, dynamic>>().singleWhere((c) => c['Property'] == 'AudioChannels');
      expect(channelLimit['Value'], '8');
      final subtitles = (profile['SubtitleProfiles'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
      expect(subtitles.any((p) => p['Format'] == 'pgssub' && p['Method'] == 'Embed'), isTrue);
      expect(subtitles.any((p) => p['Format'] == 'pgssub' && p['Method'] == 'Encode'), isTrue);
      return http.Response(jsonEncode({'MediaSources':[{
        'Id':'p81','Container':'mkv','SupportsDirectPlay':true,
        'MediaStreams':[
          {'Type':'Video','Codec':'hevc','Profile':'Main 10','DvProfile':8,
            'DvBlSignalCompatibilityId':1,'VideoRangeType':'DOVIWithHDR10Plus',
            'BitDepth':10,'Width':3840,'Height':2160},
          {'Type':'Audio','Codec':'truehd','Channels':8,'IsDefault':true},
          {'Type':'Subtitle','Codec':'pgssub','IsDefault':true,'DisplayTitle':'简英双语'},
        ],
      }]}), 200, headers: {'content-type':'application/json; charset=utf-8'});
    }));
    api.setServer('https://example.test');
    await api.login('user','password');
    final sources = await api.negotiateSources(const JellyfinItem(id:'p81',name:'P8.1',type:'Movie'));
    expect(sources.single.isDolbyVisionProfile81, true);
    api.dispose();
  });

  test('translates Jellyfin NoCompatibleStream into a source-level diagnostic', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'token','User':{'Id':'u'}}), 200);
      }
      return http.Response(jsonEncode({'ErrorCode':'NoCompatibleStream','MediaSources':[]}), 200);
    }));
    api.setServer('https://example.test');
    await api.login('user','password');
    await expectLater(
      api.negotiateSources(const JellyfinItem(id:'unavailable',name:'Movie',type:'Movie')),
      throwsA(isA<JellyfinApiException>().having(
        (e) => e.message, 'message', contains('不是播放器解码失败'))),
    );
    api.dispose();
  });

  test('distinguishes media-source list empty from unsupported source flags', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'token','User':{'Id':'u'}}), 200);
      }
      return http.Response(jsonEncode({'MediaSources':[]}), 200);
    }));
    api.setServer('https://example.test');
    await api.login('user','password');
    await expectLater(
      api.negotiateSources(const JellyfinItem(id:'empty',name:'Movie',type:'Movie')),
      throwsA(isA<JellyfinApiException>().having(
        (e) => e.message, 'message', contains('PlaybackInfo 返回了空媒体源列表'))),
    );
    api.dispose();
  });
}

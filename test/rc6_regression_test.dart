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
      expect(supported, isNot(contains('DOVIWithEL')));
      return http.Response(jsonEncode({'MediaSources':[{
        'Id':'p81','SupportsDirectPlay':true,
        'MediaStreams':[{'Type':'Video','Codec':'hevc','DvProfile':8,
          'DvBlSignalCompatibilityId':1,'VideoRangeType':'DOVIWithHDR10'}],
      }]}), 200);
    }));
    api.setServer('https://example.test');
    await api.login('user','password');
    final sources = await api.negotiateSources(const JellyfinItem(id:'p81',name:'P8.1',type:'Movie'));
    expect(sources.single.isDolbyVisionProfile81, true);
    api.dispose();
  });
}

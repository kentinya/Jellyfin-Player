import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/close_coordinator.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('window hides before reports and destroys even if server hangs', () async {
    final calls = <String>[];
    final hanging = Completer<void>();
    await closeCinemaWindow(
      hide: () async { calls.add('hide'); },
      destroy: () async { calls.add('destroy'); },
      flush: [
        () { calls.add('video'); return hanging.future; },
        () async { calls.add('audio'); throw StateError('offline'); },
      ],
      budget: const Duration(milliseconds: 20),
    );
    expect(calls, ['hide', 'video', 'audio', 'destroy']);
    hanging.complete();
  });
  test('Dolby Vision metadata detects DV profile, range and codec tag', () {
    final profile = MediaTrackInfo.fromJson({'Type':'Video','DvProfile':5,'Codec':'hevc'});
    expect(profile.isDolbyVision, true);
    expect(profile.hdrLabel, 'Dolby Vision P5');
    expect(MediaTrackInfo.fromJson({'Type':'Video','VideoRangeType':'DOVIWithHDR10'}).isDolbyVision, true);
    expect(MediaTrackInfo.fromJson({'Type':'Video','CodecTag':'dvh1'}).isDolbyVision, true);
    final p81 = MediaTrackInfo.fromJson({'Type':'Video','Codec':'hevc','DvProfile':8,
      'DvBlSignalCompatibilityId':1,'DvLevel':6,'DvVersionMajor':1,'DvVersionMinor':0,
      'BlPresentFlag':1,'RpuPresentFlag':1,'ElPresentFlag':0,'Hdr10PlusPresentFlag':true,'BitDepth':10,'VideoRangeType':'DOVIWithHDR10Plus'});
    expect(p81.isDolbyVision, true);
    expect(p81.isDolbyVisionProfile81, true);
    expect(p81.hdrLabel, 'Dolby Vision P8.1');
    expect(p81.rpuPresentFlag, 1);
    expect(p81.elPresentFlag, 0);
    expect(p81.hdr10PlusPresentFlag, true);
    expect(MediaTrackInfo.fromJson({'Type':'Video','VideoRangeType':'HDR10'}).isDolbyVision, false);
  });
  test('DV conversion requests actual video encoding and preserves start ticks', () async {
    final api = JellyfinApi(client: MockClient((request) async {
      if (request.url.path.endsWith('AuthenticateByName')) {
        return http.Response(jsonEncode({'AccessToken':'secret','User':{'Id':'u'}}), 200);
      }
      final payload = jsonDecode(request.body) as Map<String,dynamic>;
      expect(payload['EnableDirectPlay'], false);
      expect(payload['EnableDirectStream'], false);
      expect(payload['AllowVideoStreamCopy'], false);
      expect(request.url.queryParameters['StartTimeTicks'], '420000000');
      return http.Response(jsonEncode({'MediaSources':[{
        'Id':'dv','SupportsDirectPlay':true,'SupportsDirectStream':true,
        'TranscodingUrl':'/Videos/movie/master.m3u8',
      }]}), 200);
    }));
    api.setServer('https://example.test');
    await api.login('user','password');
    final sources = await api.negotiateSources(const JellyfinItem(id:'movie',name:'DV',type:'Movie'),
      forceVideoTranscode:true, startAt:const Duration(seconds:42));
    expect(sources.single.transcodeFirst, true);
    expect(sources.single.directUrl, isNull);
    api.dispose();
  });
}

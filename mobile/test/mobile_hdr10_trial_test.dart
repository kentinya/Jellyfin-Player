import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr10_trial.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const _item = JellyfinItem(
  id: 'm',
  name: 'HDR fixture',
  type: 'Movie',
  playbackPositionTicks: 900000000,
);
const _track = <String, Object>{
  'Type': 'Video',
  'VideoRangeType': 'HDR10',
  'Codec': 'hevc',
  'Profile': 'Main 10',
  'BitDepth': 10,
  'ColorTransfer': 'smpte2084',
  'ColorPrimaries': 'bt2020',
  'Width': 3840,
  'Height': 2160,
  'AverageFrameRate': 23.976,
  'BitRate': 42000000,
};

Map<String, Object> _plan(
  String id, {
  Map<String, Object?> overrides = const {},
  String audio = 'aac',
  bool direct = true,
}) =>
    {
      'Id': id,
      'Container': 'mkv',
      'SupportsDirectPlay': direct,
      'SupportsDirectStream': true,
      'TranscodingUrl': '/Videos/m/master.m3u8?VideoCodec=h264',
      'MediaStreams': [
        {..._track, ...overrides},
        {'Type': 'Audio', 'Codec': audio, 'Index': 1, 'IsDefault': true},
      ],
      'DefaultAudioStreamIndex': 1,
    };

class _Capabilities implements MobileHdr10Capabilities {
  _Capabilities({this.displays = const [true, true], this.maxWidth = 3840});
  final List<bool> displays;
  final int maxWidth;
  var displayReads = 0;
  final checked = <MediaTrackInfo>[];

  @override
  Future<bool> displaySupportsHdr10() async =>
      displays[(displayReads++).clamp(0, displays.length - 1)];

  @override
  Future<bool> supportsHdr10Video(MediaTrackInfo video) async {
    checked.add(video);
    return video.width! <= maxWidth;
  }
}

JellyfinApi _api(
  List<Map<String, Object>> plans,
  List<(Uri, Map<String, dynamic>)> requests,
) =>
    JellyfinApi(client: MockClient((request) async {
      requests
          .add((request.url, jsonDecode(request.body) as Map<String, dynamic>));
      return http.Response(jsonEncode({'MediaSources': plans}), 200,
          headers: {'content-type': 'application/json'});
    }))
      ..restoreSession(
          serverUrl: 'https://example.test/jf',
          savedToken: 'token',
          savedUserId: 'viewer',
          savedUsername: 'viewer');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one-time trial only asks for HEVC HDR10 direct play at time zero',
      () async {
    final requests = <(Uri, Map<String, dynamic>)>[];
    final api = _api([
      _plan('4k'),
      _plan('1080', overrides: {
        'Width': 1920,
        'Height': 1080,
      })
    ], requests);
    addTearDown(api.dispose);
    final capabilities = _Capabilities(maxWidth: 1920);
    final result =
        await negotiateMobileHdr10Trial(api, _item, capabilities: capabilities);
    expect(result.plan.mediaSourceId, '1080');
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.url.queryParameters['static'], 'true');
    expect(result.engineStart, Duration.zero);
    expect(capabilities.checked.map((video) => video.width), [3840, 1920]);
    expect(capabilities.displayReads, 2);
    final (uri, body) = requests.single;
    expect(uri.queryParameters['StartTimeTicks'], '0');
    expect(body['EnableDirectPlay'], isTrue);
    expect(body['EnableTranscoding'], isFalse);
    expect(body['EnableDirectStream'], isFalse);
    expect(body['DeviceProfile']['TranscodingProfiles'], isEmpty);
    final codecs = body['DeviceProfile']['CodecProfiles'] as List;
    expect(codecs.single['Conditions'].first['Value'], 'HDR10');
  });

  test('no reported display HDR10 means no server negotiation at all',
      () async {
    final requests = <(Uri, Map<String, dynamic>)>[];
    final api = _api([_plan('4k')], requests);
    addTearDown(api.dispose);
    await expectLater(
        negotiateMobileHdr10Trial(
          api,
          _item,
          capabilities: _Capabilities(displays: [false]),
        ),
        throwsA(isA<JellyfinApiException>()));
    expect(requests, isEmpty);
  });

  test('rechecks screen after negotiation and never falls back to transcode',
      () async {
    final requests = <(Uri, Map<String, dynamic>)>[];
    final api = _api([_plan('4k')], requests);
    addTearDown(api.dispose);
    await expectLater(
        negotiateMobileHdr10Trial(
          api,
          _item,
          capabilities: _Capabilities(displays: [true, false]),
        ),
        throwsA(isA<JellyfinApiException>()));
    expect(requests, hasLength(1));
  });

  test('rejects DV, HDR10+, HLG, incomplete and contradictory track metadata',
      () {
    for (final fields in <Map<String, Object?>>[
      {'DvProfile': 8},
      {'RpuPresentFlag': 1},
      {'ElPresentFlag': 1},
      {'CodecTag': 'dvh1'},
      {'Hdr10PlusPresentFlag': true},
      {'VideoRangeType': 'HDR10Plus'},
      {'VideoRangeType': 'HLG'},
      {'VideoRangeType': null},
      {'AverageFrameRate': null},
      {'BitDepth': null},
      {'BitDepth': 8},
      {'ColorPrimaries': 'bt709'},
      {'ColorTransfer': 'arib-std-b67'},
      {'Profile': 'Main'},
    ]) {
      expect(isHdr10TrialTrack(MediaTrackInfo.fromJson({..._track, ...fields})),
          isFalse,
          reason: fields.toString());
    }
    expect(isHdr10TrialTrack(MediaTrackInfo.fromJson(_track)), isTrue);
  });

  test('an incompatible soundtrack cannot trigger a fallback in a trial',
      () async {
    final requests = <(Uri, Map<String, dynamic>)>[];
    final api = _api([_plan('4k', audio: 'truehd')], requests);
    addTearDown(api.dispose);
    final capabilities = _Capabilities();
    await expectLater(
        negotiateMobileHdr10Trial(api, _item, capabilities: capabilities),
        throwsA(isA<JellyfinApiException>()));
    expect(requests, hasLength(1));
    expect(capabilities.checked, isEmpty);
  });

  test('a trial cannot open server encode and the unprobed selector blocks HDR',
      () async {
    final requests = <(Uri, Map<String, dynamic>)>[];
    final api = _api([_plan('no-direct', direct: false)], requests);
    addTearDown(api.dispose);
    await expectLater(
        negotiateMobileHdr10Trial(api, _item, capabilities: _Capabilities()),
        throwsA(isA<JellyfinApiException>()));
    expect(requests.single.$2['EnableTranscoding'], isFalse);
    final normal = androidSourceProfile(MobileSourceMode.originalOnly,
        hevcProfiles: {'main 10'});
    final profiles = normal['CodecProfiles'] as List;
    final hevc = profiles.singleWhere((value) => value['Codec'] == 'hevc');
    expect(hevc['Conditions'].first['Value'], 'SDR');
  });

  test('native bridge probes the exact size, rate and bitrate when reported',
      () async {
    const channel =
        MethodChannel('app.jellyfincinema/android_video_capabilities');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'displayHdrSnapshot') {
        return {
          'types': [2],
          'modeSpecific': true
        };
      }
      expect(call.method, 'supportsHdr10');
      expect(call.arguments,
          {'width': 3840, 'height': 2160, 'fps': 23.976, 'bitrate': 42000000});
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const native = AndroidHdr10Capabilities();
    expect(await native.displaySupportsHdr10(), isTrue);
    expect(await native.supportsHdr10Video(MediaTrackInfo.fromJson(_track)),
        isTrue);
  });
}

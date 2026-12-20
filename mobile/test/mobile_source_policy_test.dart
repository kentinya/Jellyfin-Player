import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr10_trial.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_audio.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_video.dart';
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
}) =>
    PlaybackPlan(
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

class _Caps implements MobileVideoCapabilities {
  _Caps(this.profiles, {this.maxWidth = 1920});
  final int maxWidth;
  final Set<String> profiles;
  final checked = <MediaTrackInfo>[];

  @override
  Future<Set<String>> hevcProfiles() async => profiles;

  @override
  Future<bool> supportsHevc(MediaTrackInfo video) async {
    checked.add(video);
    return (video.width ?? 0) <= maxWidth;
  }
}

class _Hdr10Output implements MobileHdrFormatCapabilities {
  const _Hdr10Output({this.dolby = false, this.plus = false,
      this.plusDecoder = true});
  final bool dolby, plus, plusDecoder;
  @override
  Future<Set<int>> displayTypes() async => {2, if (dolby) 1, if (plus) 4};
  @override
  Future<bool> supports(MobileHdrFormat format, MediaTrackInfo track) async =>
      track.width == 3840 && (format == MobileHdrFormat.hdr10 ||
          (dolby && format == MobileHdrFormat.dolby10) ||
          (plusDecoder && format == MobileHdrFormat.hdr10Plus));
}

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

Map<String, Object?> _hevc(String id, int width,
        {String profile = 'Main 10'}) =>
    {
      'Id': id,
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {
          'Type': 'Video',
          'Codec': 'hevc',
          'Profile': profile,
          'Width': width,
          'Height': width == 3840 ? 2160 : 1080,
          'AverageFrameRate': 30,
          'VideoRangeType': 'SDR',
        }
      ],
    };

String _advertisedVideo(Map<String, dynamic> req) =>
    req['DeviceProfile']['DirectPlayProfiles'][0]['VideoCodec'] as String;

Map<String, Object?> _withAudio(
  Map<String, Object?> source,
  String codec, {
  String? url,
}) =>
    {
      ...source,
      'Container': 'mkv',
      'DefaultAudioStreamIndex': 3,
      'MediaStreams': [
        ...source['MediaStreams'] as List,
        {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'IsDefault': true},
        {'Type': 'Audio', 'Index': 3, 'Codec': codec},
      ],
      if (url != null) 'TranscodingUrl': url,
    };

class _ExtraCaps implements MobileExtraVideoCapabilities {
  const _ExtraCaps(this.available);
  final Set<String> available;

  @override
  Future<Set<String>> modes() async => available;

  @override
  Future<bool> supports(MediaTrackInfo video) async =>
      (video.width ?? 0) <= 1920;
}

Map<String, Object?> _extra(
        String id, String codec, String profile, int width, int bits) =>
    {
      'Id': id,
      'Container': 'webm',
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {
          'Type': 'Video',
          'Width': width,
          'Height': width == 3840 ? 2160 : 1080,
          'AverageFrameRate': 30,
          'Codec': codec,
          'Profile': profile,
          'BitDepth': bits,
          'VideoRangeType': 'SDR'
        },
        {'Type': 'Audio', 'Codec': 'opus'},
      ],
    };

class _HdrCaps implements MobileHdr10Capabilities {
  _HdrCaps({this.display = const [true, true], this.decoder = true});
  final List<bool> display;
  final bool decoder;
  final checked = <MediaTrackInfo>[];
  int displays = 0;

  @override
  Future<bool> displaySupportsHdr10() async =>
      display[displays++ % display.length];

  @override
  Future<bool> supportsHdr10Video(MediaTrackInfo video) async {
    checked.add(video);
    return decoder;
  }
}

Map<String, Object?> _hdr({String range = 'HDR10', String? serverPath}) => {
      'Id': 'hdr-edition',
      'Container': 'mkv',
      'SupportsDirectPlay': true,
      if (serverPath != null) 'TranscodingUrl': serverPath,
      'TranscodingSubProtocol': 'hls',
      'Bitrate': 21000000,
      'MediaStreams': [
        {
          'Type': 'Video',
          'Codec': 'hevc',
          'Profile': 'Main 10',
          'BitDepth': 10,
          'Width': 3840,
          'Height': 2160,
          'AverageFrameRate': 23.976,
          'VideoRangeType': range,
          'ColorTransfer': 'smpte2084',
          'ColorPrimaries': 'bt2020',
          if (range.contains('DOVI')) 'DvProfile': 8,
        },
        {'Type': 'Audio', 'Codec': 'aac', 'Index': 1},
      ],
    };

void main() {
  test('ordinary playback locks HDR original before checking either engine', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [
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
        MobileHdrSourceKind.hdr10, MobileHdrFormat.sdrBase, toneMapToSdr: true));
    expect(identical(output.plan, original.plan), isTrue);
    expect(output.url, original.url);
    expect(output.engineStart, original.engineStart);
    expect(requests.single['MediaSourceId'], 'hdr-edition');
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(requests.single['EnableDirectStream'], isFalse);
  });

  test('P10 compatible bases depend on compatibility metadata, not PQ alone', () {
    MediaTrackInfo track(int? compatibility, String range, String transfer) =>
        MediaTrackInfo(type: 'Video', codec: 'av1', profile: 'Main',
          bitDepth: 10, width: 3840, height: 1920, frameRate: 23.976,
          dolbyVisionProfile: 10, dvBlSignalCompatibilityId: compatibility,
          videoRangeType: range, colorTransfer: transfer, colorPrimaries: 'bt2020');
    final nativeOnly = hdrSourceKind(track(0, 'DOVI', 'smpte2084'));
    expect(nativeOnly, MobileHdrSourceKind.dv100);
    expect(hdrOutputOrder(nativeOnly), [MobileHdrFormat.dolby10]);
    expect(mobileAv1Dolby10Base(hdrSourceKind(track(1, 'DOVI', 'smpte2084'))),
        MobileHdrFormat.hdr10);
    expect(hdrSourceKind(track(1, 'DOVIWithHDR10Plus', 'smpte2084')),
        MobileHdrSourceKind.dv101);
    expect(hdrSourceKind(track(4, 'DOVIWithHDR10Plus', 'smpte2084')), isNull);
    expect(hdrSourceKind(track(1, 'DOVIWithHDR10Plus', 'arib-std-b67')), isNull);
    expect(mobileAv1Dolby10Base(hdrSourceKind(track(null, 'DOVIWithHLG', 'arib-std-b67'))),
        MobileHdrFormat.hlg);
    expect(hdrSourceKind(track(4, 'DOVIWithHDR10', 'smpte2084')), isNull);
    expect(hdrSourceKind(track(9, 'DOVI', 'smpte2084')), isNull);
  });

  test('P10 reoffers only the compatible edition after NoCompatibleStream', () async {
    final requests = <Map<String, dynamic>>[];
    final api = JellyfinApi(client: MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      requests.add(body);
      final first = requests.length == 1;
      final source = {
        'Id': 'compatible-av1', 'Container': 'mkv',
        'SupportsDirectPlay': !first,
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'av1', 'Profile': 'Main', 'BitDepth': 10,
            'Width': 3840, 'Height': 1920, 'AverageFrameRate': 23.976,
            'VideoRangeType': 'DOVIWithHDR10Plus',
            'ColorTransfer': 'smpte2084', 'ColorPrimaries': 'bt2020',
            'DvProfile': 10, 'DvBlSignalCompatibilityId': 1},
          {'Type': 'Audio', 'Codec': 'aac', 'Index': 2},
        ],
      };
      return http.Response(jsonEncode({
        if (first) 'ErrorCode': 'NoCompatibleStream',
        'MediaSources': [source],
      }), 200, headers: {'content-type': 'application/json'});
    }))..restoreSession(serverUrl: 'https://example.test/jf',
         savedToken: 'demo', savedUserId: 'viewer', savedUsername: 'viewer');
    addTearDown(api.dispose);
    final source = await negotiateMobileSource(api, _movie,
        mode: MobileSourceMode.originalOnly,
        capabilities: _Caps({}), extraVideo: const _ExtraCaps({}),
        extendedHdr: const _Hdr10Output(),
        mediaSourceId: 'compatible-av1', audioStreamIndex: 2);
    expect(requests, hasLength(2));
    expect(requests.every((r) => r['EnableTranscoding'] == false), isTrue);
    expect(requests.last['MediaSourceId'], 'compatible-av1');
    expect(requests.last['AudioStreamIndex'], 2);
    final profile = requests.last['DeviceProfile'] as Map;
    final av1 = (profile['CodecProfiles'] as List).whereType<Map>()
        .singleWhere((entry) => entry['Codec'] == 'av1');
    expect((av1['Conditions'] as List).whereType<Map>().singleWhere(
        (entry) => entry['Property'] == 'VideoRangeType')['Value'],
        contains('DOVIWithHDR10Plus'));
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.hdrRoute?.output, MobileHdrFormat.hdr10);
    expect(source.hdrRoute?.baseLayer, isTrue);
  });
  test('dual HDR originals prefer Dolby, then a supported HDR10+ base', () async {
    for (final (profile, codec, range, compatibility) in [
      (7, 'hevc', 'DOVIWithELHDR10Plus', 6),
      (8, 'hevc', 'DOVIWithHDR10Plus', 1),
      (10, 'av1', 'DOVIWithHDR10Plus', 1),
    ]) {
      final api = _negotiator([], (_) => [
        {
          'Id': 'dual-hdr',
          'Container': 'mkv',
          'SupportsDirectPlay': true,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': codec,
              'Profile': codec == 'av1' ? 'Main' : 'Main 10', 'BitDepth': 10,
              'Width': 3840, 'Height': 2160, 'AverageFrameRate': 23.976,
              'VideoRangeType': range, 'ColorTransfer': 'smpte2084',
              'ColorPrimaries': 'bt2020', 'DvProfile': profile,
              'DvBlSignalCompatibilityId': compatibility},
          ],
        },
      ]);
      addTearDown(api.dispose);
      Future<MobileHdrRoute?> select(_Hdr10Output output) async =>
          (await negotiateMobileSource(api, _movie,
            useFixedOriginalProfile: true, allowDolbyHdr10Plus: true,
            capabilities: _Caps({'main 10'}),
            extraVideo: const _ExtraCaps({}), extendedHdr: output,
          )).hdrRoute;
      final preferred = await select(const _Hdr10Output(plus: true));
      expect(preferred?.output, MobileHdrFormat.hdr10Plus);
      expect(preferred?.usesMedia3, isTrue);
      expect((await select(const _Hdr10Output(plus: true, plusDecoder: false)))
          ?.output, MobileHdrFormat.hdr10);
      expect((await select(const _Hdr10Output()))?.output, MobileHdrFormat.hdr10);
      if (profile == 10) {
        expect((await select(const _Hdr10Output(dolby: true, plus: true)))
            ?.output, MobileHdrFormat.dolby10);
      }
    }
  });
  test('fixed original profile is identical across devices before local HEVC checks',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [
          {
            'Id': 'hevc-source',
            'Container': 'mkv',
            'SupportsDirectPlay': true,
            'MediaStreams': [
              {'Type': 'Video', 'Codec': 'hevc', 'Profile': 'Main',
                'VideoRangeType': 'SDR'},
            ],
          },
        ]);
    final supported = await negotiateMobileSource(api, _movie,
        useFixedOriginalProfile: true,
        capabilities: _Caps({'main'}), extraVideo: const _ExtraCaps({}));
    expect(supported.delivery, VideoDelivery.directPlay);
    await expectLater(
      negotiateMobileSource(api, _movie,
          useFixedOriginalProfile: true,
          capabilities: _Caps({}), extraVideo: const _ExtraCaps({})),
      throwsA(isA<MobileOriginalUnsupported>()),
    );
    expect(requests, hasLength(2));
    expect(requests[0]['DeviceProfile'], requests[1]['DeviceProfile']);
    expect(requests.every((r) => r['EnableTranscoding'] == false &&
        r['EnableDirectStream'] == false), isTrue);
    final profile = requests.first['DeviceProfile'] as Map;
    expect(profile, containsPair('MaxStreamingBitrate', null));
    expect(profile, containsPair('MaxStaticBitrate', null));
    expect(requests.first.containsKey('MaxStreamingBitrate'), isFalse);
    expect(profile['CodecProfiles'], isEmpty);
    expect(profile['TranscodingProfiles'], isEmpty);
    expect(profile['DirectPlayProfiles'], [
      {'Type': 'Video', 'Container': '', 'VideoCodec': '', 'AudioCodec': ''},
      {'Type': 'Audio', 'Container': '', 'AudioCodec': ''},
    ]);
  });

  test('a fixed profile does not bypass a Jellyfin direct play refusal', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [
          {
            'Id': 'denied',
            'Container': 'mkv',
            'SupportsDirectPlay': false,
            'SupportsDirectStream': true,
            'MediaStreams': [
              {'Type': 'Video', 'Codec': 'h264', 'VideoRangeType': 'SDR'},
            ],
          },
        ]);
    await expectLater(
      negotiateMobileSource(api, _movie, useFixedOriginalProfile: true,
          capabilities: _Caps({}), extraVideo: const _ExtraCaps({})),
      throwsA(isA<JellyfinNoPlaybackPath>()),
    );
    expect(requests, hasLength(1));
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test('original TS with AAC only does not require a video renderer', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [{
      'Id': 'aac-only-ts',
      'Container': 'ts',
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {'Type': 'Audio', 'Codec': 'aac', 'Index': 0},
      ],
    }]);
    final source = await negotiateMobileSource(api, _movie,
        mode: MobileSourceMode.originalOnly, allowAllOriginalTracks: true,
        capabilities: _Caps(const {}), extraVideo: const _ExtraCaps({}));
    expect(source.audioOnly, isTrue);
    expect(source.url.queryParameters['static'], 'true');
    expect(source.url.queryParameters['mediaSourceId'], 'aac-only-ts');
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test('AV1 High MP4 without audio uses local software on the original', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [{
      'Id': 'av1-high-mp4',
      'Container': 'mp4',
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'av1', 'Profile': 'High',
          'BitDepth': 10, 'VideoRangeType': 'SDR'},
      ],
    }]);
    final source = await negotiateMobileSource(api, _movie,
        mode: MobileSourceMode.originalOnly, allowAllOriginalTracks: true,
        allowAv1HighSoftware: true, capabilities: _Caps(const {}),
        extraVideo: const _ExtraCaps({}));
    final profile = requests.single['DeviceProfile'] as Map;
    expect(profile['CodecProfiles'], isEmpty);
    expect(profile['DirectPlayProfiles'][0]['VideoCodec'], isEmpty);
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.softwareDecode, isTrue);
    expect(source.audioOnly, isFalse);
  });

  test('AV1 High with Vorbis and unknown bit depth can negotiate original', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (body) {
      final profile = body['DeviceProfile'] as Map;
      expect(profile['CodecProfiles'], isEmpty);
      expect(profile['DirectPlayProfiles'][0]['VideoCodec'], isEmpty);
      return [{
        'Id': 'high-vorbis',
        'Container': 'mkv',
        'Bitrate': 89470000,
        'SupportsDirectPlay': true,
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'av1', 'Profile': 'High',
            'Width': 3840, 'Height': 2160, 'RealFrameRate': 50,
            'VideoRangeType': 'SDR'},
          {'Type': 'Audio', 'Codec': 'vorbis', 'Index': 1},
        ],
      }];
    });
    final source = await negotiateMobileSource(api, _movie,
        mode: MobileSourceMode.originalOnly, allowAllOriginalTracks: true,
        allowAv1HighSoftware: true, capabilities: _Caps(const {}),
        extraVideo: const _ExtraCaps({}));
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.plan.videoTrack?.bitDepth, isNull);
    expect(source.softwareDecode, isTrue);
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test('original attempt lets Jellyfin offer uncommon container and audio', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (body) => [{
      'Id': 'legacy-avi',
      'Container': 'avi',
      'SupportsDirectPlay': true,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'h264', 'VideoRangeType': 'SDR'},
        {'Type': 'Audio', 'Codec': 'wmav2', 'Index': 1},
      ],
    }]);
    final source = await negotiateMobileSource(api, _movie,
      mode: MobileSourceMode.originalOnly, allowAllOriginalTracks: true,
      capabilities: _Caps(const {}), extraVideo: const _ExtraCaps({}));
    final profile = requests.single['DeviceProfile']['DirectPlayProfiles'][0] as Map;
    expect(profile['Container'], '');
    expect(profile['AudioCodec'], '');
    expect(profile['VideoCodec'], '');
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.audioOnly, isFalse);
    expect(source.url.host, 'example.test');
    expect(source.url.queryParameters['static'], 'true');
  });

  test('unknown embedded subtitle is retained on exact local-subtitle retry', () async {
    final calls = <Map<String, dynamic>>[];
    final api = JellyfinApi(client: MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      calls.add(body);
      final original = body['SubtitleStreamIndex'] == -1;
      return http.Response(jsonEncode({
        if (!original) 'ErrorCode': 'NoCompatibleStream',
        'MediaSources': [{
          'Id': 'same-edition', 'Container': 'mkv', 'SupportsDirectPlay': original,
          'DefaultSubtitleStreamIndex': 3,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'h264', 'VideoRangeType': 'SDR'},
            {'Type': 'Subtitle', 'Codec': 'dvdsub', 'Index': 3, 'IsDefault': true},
          ],
        }],
      }), 200, headers: {'content-type': 'application/json'});
    }))..restoreSession(serverUrl: 'https://example.test/jf', savedToken: 'token',
      savedUserId: 'viewer', savedUsername: 'viewer');
    final source = await negotiateMobileSource(api, _movie,
      mode: MobileSourceMode.originalOnly, allowAllOriginalTracks: true,
      capabilities: _Caps(const {}), extraVideo: const _ExtraCaps({}));
    expect(calls, hasLength(2));
    expect(calls.last['MediaSourceId'], 'same-edition');
    expect(calls.last['SubtitleStreamIndex'], -1);
    expect(calls.last['EnableTranscoding'], isFalse);
    expect(source.plan.tracks.last.codec, 'dvdsub');
    expect(source.plan.serverSubtitleStreamIndex, isNull);
    expect(source.delivery, VideoDelivery.directPlay);
  });
  test('400 Mbps Main10 HEVC with a confirmed decoder and EAC3 stays original',
      () async {
    const sourceBitrate = 400000000;
    final requests = <Map<String, dynamic>>[];
    final cap = _Caps({'main 10'}, maxWidth: 3840);
    final source = await negotiateMobileSource(
      _negotiator(requests, (request) {
          final profile = request['DeviceProfile'] as Map;
          int? limit(String key) =>
              profile.containsKey(key) ? profile[key] as int? : 8000000;
          final streamingLimit = limit('MaxStreamingBitrate');
          final staticLimit = limit('MaxStaticBitrate');
          return [
            {
              ..._withAudio(_hevc('4k-sdr', 3840, profile: 'Main10'), 'eac3'),
              'Bitrate': sourceBitrate,
              'SupportsDirectPlay':
                  (streamingLimit == null || streamingLimit >= sourceBitrate) &&
                      (staticLimit == null || staticLimit >= sourceBitrate),
            },
          ];
        }),
        _movie,
      capabilities: cap,
      audio: MobileAudioCapabilities.fromDecoders(['eac3']),
    );
    expect(cap.checked.single.width, 3840);
    expect(source.delivery, VideoDelivery.directPlay);
    expect(requests.single['EnableTranscoding'], false);
  });

  const rejectedMkv = {
    'Id': 'mkv',
    'Container': 'mkv',
    'SupportsDirectPlay': false,
    'SupportsDirectStream': false,
    'DefaultSubtitleStreamIndex': 2,
    'MediaStreams': [
      {
        'Type': 'Video',
        'Codec': 'hevc',
        'Profile': 'Main 10',
        'Width': 3840,
        'Height': 2160,
        'AverageFrameRate': 23.976,
        'VideoRangeType': 'DOVIWithHDR10',
      },
      {'Type': 'Audio', 'Codec': 'truehd', 'Index': 1, 'Channels': 8},
      {'Type': 'Subtitle', 'Codec': 'pgssub', 'Index': 2, 'IsDefault': true},
    ],
  };

  test('installed Media3 TrueHD plays only the verified P8.1 HDR10 base original',
      () async {
    final requests = <Map<String, dynamic>>[];
    final video = {
      ...(rejectedMkv['MediaStreams'] as List).first as Map,
      'DvProfile': 8,
      'DvBlSignalCompatibilityId': 1,
      'BlPresentFlag': 1,
      'ColorTransfer': 'smpte2084',
      'ColorPrimaries': 'bt2020',
      'BitDepth': 10,
    };
    final api = _negotiator(requests, (body) {
      final profiles = (body['DeviceProfile'] as Map)['DirectPlayProfiles'] as List;
      final mkv = profiles.firstWhere((profile) => profile['Container'] == 'mkv') as Map;
      return [{
        ...rejectedMkv,
        'SupportsDirectPlay': (mkv['AudioCodec'] as String).split(',').contains('truehd'),
        'MediaStreams': [video, ...(rejectedMkv['MediaStreams'] as List).skip(1)],
      }];
    });
    final source = await negotiateMobileSource(api, _movie,
        allowMedia3TrueHd: true,
        capabilities: _Caps({'main 10'}, maxWidth: 3840),
        extendedHdr: const _Hdr10Output());
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.hdrRoute?.usesMedia3, true);
    expect(source.hdrRoute?.media3Hdr10Base, true);
    expect(source.hdrRoute?.baseLayer, true);
    expect(requests.single['EnableTranscoding'], false);
    requests.clear();
    await expectLater(
        negotiateMobileSource(api, _movie,
            capabilities: _Caps({'main 10'}, maxWidth: 3840),
            extendedHdr: const _Hdr10Output()),
        throwsA(isA<JellyfinNoPlaybackPath>()));
    expect(requests.every((body) => body['EnableTranscoding'] == false), true);
  });

  test('strict decline only exposes known server reason labels and never a URL',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (body) => [{
      ...rejectedMkv,
      if (body['SubtitleStreamIndex'] == null)
        'TranscodingUrl': '/Videos/movie/master.m3u8?api_key=Secret'
            '&TranscodeReasons=AudioCodecNotSupported,HiddenID111,SubtitleCodecNotSupported',
    }]);
    await expectLater(
      negotiateMobileSource(api, _movie, capabilities: _Caps({'main 10'})),
      throwsA(isA<JellyfinNoPlaybackPath>()
        .having((error) => error.message, 'safe reasons',
            allOf(contains('音频编码不受支持'), contains('字幕格式不受支持'),
                isNot(contains('Secret')), isNot(contains('HiddenID111')),
                isNot(contains('master.m3u8'))))),
    );
  });

  test('original preferred negotiates H264/AAC if an HDR MKV has no path',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (body) => [
              if (body['AllowVideoStreamCopy'] == false)
                {
                  ...rejectedMkv,
                  'TranscodingUrl':
                      '/Videos/movie/master.m3u8?VideoCodec=h264&AudioCodec=aac&AllowAudioStreamCopy=false',
                  'TranscodingSubProtocol': 'hls',
                }
              else
                rejectedMkv,
            ]);
    final source = await negotiateMobileSource(
      api,
      _movie,
      mode: MobileSourceMode.originalPreferred,
      capabilities: _Caps({'main 10'}),
    );
    expect(source.delivery, VideoDelivery.videoTranscode);
    expect(source.url.queryParameters['AudioCodec'], 'aac');
    expect(requests.length, 3);
    expect(requests[1]['SubtitleStreamIndex'], -1);
    expect(requests.last['AllowVideoStreamCopy'], false);
    expect(requests.last['AllowAudioStreamCopy'], false);
  });

  test('a PGS conversion offer does not preempt a confirmed HDR10 base original',
      () async {
    final requests = <Map<String, dynamic>>[];
    final video = {
      ...(rejectedMkv['MediaStreams'] as List).first as Map,
      'DvProfile': 8,
      'DvBlSignalCompatibilityId': 1,
      'BlPresentFlag': 1,
      'ColorTransfer': 'smpte2084',
      'ColorPrimaries': 'bt2020',
      'BitDepth': 10,
    };
    final api = _negotiator(requests, (body) => [
          {
            ...rejectedMkv,
            'MediaStreams': [video, ...(rejectedMkv['MediaStreams'] as List).skip(1)],
            'SupportsDirectPlay': body['SubtitleStreamIndex'] == -1,
            'TranscodingUrl': '/Videos/movie/master.m3u8?VideoCodec=h264&AudioCodec=aac',
            'TranscodingSubProtocol': 'hls',
          },
        ]);
    final result = await negotiateMobileSource(api, _movie,
        mode: MobileSourceMode.originalPreferred,
        capabilities: _Caps({'main 10'}, maxWidth: 3840),
        extendedHdr: const _Hdr10Output(),
        audio: MobileAudioCapabilities.fromDecoders(['truehd']));
    expect(requests, hasLength(2));
    expect(requests.last['MediaSourceId'], 'mkv');
    expect(requests.last['SubtitleStreamIndex'], -1);
    expect(requests.last['EnableTranscoding'], false);
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.hdrRoute?.output, MobileHdrFormat.hdr10);
    expect(result.sourceCount, 1);
    expect(result.plan.tracks.any((track) => track.codec == 'pgssub'), isTrue);
  });

  test('a refused PGS retry keeps only the existing server transcode', () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [
          {
            ...rejectedMkv,
            'TranscodingUrl': '/Videos/movie/master.m3u8?VideoCodec=h264&AudioCodec=aac',
            'TranscodingSubProtocol': 'hls',
          },
        ]);
    final result = await api.negotiateSources(_movie, preferDirectWithEmbeddedPgs: true);
    expect(requests, hasLength(2));
    expect(requests.last['EnableTranscoding'], false);
    expect(result.single.directUrl, isNull);
    expect(result.single.transcodeUrl, isNotNull);
  });

  for (final (dv, compatibility, allowed) in [(8, 1, true), (5, 0, false)]) {
    test('coarse DOVI enum only retries an explicitly signaled HDR10-compatible base ($dv.$compatibility)',
        () async {
      final requests = <Map<String, dynamic>>[];
      final video = {
        ...(rejectedMkv['MediaStreams'] as List).first as Map,
        'VideoRangeType': 'DOVI',
        'DvProfile': dv,
        'DvBlSignalCompatibilityId': compatibility,
        'BlPresentFlag': 1,
        'ColorTransfer': 'smpte2084',
        'ColorPrimaries': 'bt2020',
        'BitDepth': 10,
      };
      bool advertisesCoarseDovi(Map<String, dynamic> request) {
        final profile = request['DeviceProfile'] as Map;
        final codec = (profile['CodecProfiles'] as List)
            .singleWhere((item) => item['Codec'] == 'hevc') as Map;
        final range = (codec['Conditions'] as List)
            .singleWhere((entry) => entry['Property'] == 'VideoRangeType') as Map;
        return (range['Value'] as String).split('|').contains('DOVI');
      }
      final api = _negotiator(requests, (body) => [
            {
              ...rejectedMkv,
              'MediaStreams': [
                video,
                ...(rejectedMkv['MediaStreams'] as List).skip(1),
              ],
              'SupportsDirectPlay': advertisesCoarseDovi(body),
            }
          ]);
      final opening = negotiateMobileSource(api, _movie,
          capabilities: _Caps({'main 10'}, maxWidth: 3840),
          extendedHdr: const _Hdr10Output(),
          audio: MobileAudioCapabilities.fromDecoders(['truehd']));
      if (allowed) {
        final result = await opening;
        expect(result.delivery, VideoDelivery.directPlay);
        expect(result.hdrRoute?.output, MobileHdrFormat.hdr10);
      } else {
        await expectLater(opening, throwsA(isA<JellyfinApiException>()));
      }
      expect(requests, hasLength(2));
      expect(advertisesCoarseDovi(requests.first), false);
      expect(advertisesCoarseDovi(requests.last), allowed);
      expect(requests.last['MediaSourceId'], 'mkv');
      expect(requests.last['EnableTranscoding'], false);
      expect(requests.last['SubtitleStreamIndex'], -1);
    });
  }

  test('strict original never requests conversion for the same HDR MKV',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests, (_) => [rejectedMkv]);
    await expectLater(
      negotiateMobileSource(api, _movie, capabilities: _Caps({'main 10'})),
      throwsA(isA<JellyfinApiException>()),
    );
    expect(requests.length, 2);
    expect(requests.every((body) => body['EnableTranscoding'] == false), true);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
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
      'normal HDR10 direct play honors resume when screen and exact stream pass',
      () async {
    final requests = <Map<String, dynamic>>[];
    final hdr = _HdrCaps();
    final selected = await negotiateMobileSource(
      _negotiator(requests, (_) => [_hdr()]),
      _movie,
      capabilities: _Caps({'main 10'}),
      hdr10: hdr,
    );
    expect(requests, hasLength(1));
    expect(requests.single['DeviceProfile']['Name'], contains('HDR10'));
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(hdr.checked.single.width, 3840);
    expect(hdr.checked.single.frameRate, 23.976);
    expect(hdr.displays, 2);
    expect(selected.delivery, VideoDelivery.directPlay);
    expect(selected.plan.isHdr, isTrue);
    expect(selected.engineStart, _resume);
    expect(selected.timelineOffset, Duration.zero);
  });

  for (final capability in [
    _HdrCaps(display: [false]),
    _HdrCaps(decoder: false),
    _HdrCaps(display: [true, false]),
  ]) {
    test(
        'unverified HDR capability blocks direct play without enabling server transcode ${capability.display}/${capability.decoder}',
        () async {
      final requests = <Map<String, dynamic>>[];
      await expectLater(
        negotiateMobileSource(
          _negotiator(requests, (_) => [_hdr()]),
          _movie,
          capabilities: _Caps({'main 10'}),
          hdr10: capability,
        ),
        throwsA(isA<JellyfinApiException>()),
      );
      expect(requests, hasLength(1));
      expect(requests.single['EnableTranscoding'], isFalse);
    });
  }

  test(
      'original preferred falls to negotiated video compatibility, not a purported HDR copy',
      () async {
    final requests = <Map<String, dynamic>>[];
    final selected = await negotiateMobileSource(
      _negotiator(
          requests,
          (request) => [
                if (requests.length == 1)
                  _hdr(
                      serverPath:
                          '/Videos/movie/master.m3u8?VideoCodec=copy&AudioCodec=copy')
                else
                  _hdr(
                      serverPath:
                          '/Videos/movie/master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false'),
              ]),
      _movie,
      capabilities: _Caps({'main 10'}),
      hdr10: _HdrCaps(decoder: false),
      mode: MobileSourceMode.originalPreferred,
    );
    expect(requests, hasLength(2));
    expect(requests.last['AllowVideoStreamCopy'], isFalse);
    expect(selected.delivery, VideoDelivery.videoTranscode);
    expect(selected.serverPath, isTrue);
    expect(selected.engineStart, _resume);
  });

  for (final range in ['DOVIWithHDR10', 'HDR10Plus', 'HLG']) {
    test('$range cannot borrow plain HDR10 permission', () async {
      final requests = <Map<String, dynamic>>[];
      final caps = _HdrCaps();
      await expectLater(
        negotiateMobileSource(
          _negotiator(requests, (_) => [_hdr(range: range)]),
          _movie,
          capabilities: _Caps({'main 10'}),
          hdr10: caps,
        ),
        throwsA(isA<JellyfinApiException>()),
      );
      expect(caps.checked, isEmpty);
      expect(requests.single['EnableTranscoding'], isFalse);
    });
  }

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
        serverPath: 'master.m3u8?VideoCodec=copy&AudioCodec=copy'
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
          serverPath: 'stream.mp4?VideoCodec=copy&AudioCodec=aac'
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

  test('claims HEVC only on reporting devices and checks the real edition',
      () async {
    final requests = <Map<String, dynamic>>[];
    final capable = _Caps({'main 10'});
    final api = _negotiator(
        requests,
        (_) => [
              _hevc('4k', 3840),
              _hevc('1080p', 1920),
            ]);
    addTearDown(api.dispose);
    final source =
        await negotiateMobileSource(api, _movie, capabilities: capable);
    expect(_advertisedVideo(requests.single), 'h264,hevc');
    expect(
        requests.single['DeviceProfile']['CodecProfiles'][1]['Conditions'][1]
            ['Value'],
        'main 10|main10');
    expect(capable.checked.map((v) => v.width), [3840, 1920]);
    expect(capable.checked.last.frameRate, 30);
    expect(source.plan.mediaSourceId, '1080p');
    expect(source.delivery, VideoDelivery.directPlay);
  });

  test(
      'does not claim HEVC on unverified devices or silently transcode in strict mode',
      () async {
    final requests = <Map<String, dynamic>>[];
    final unverified = _Caps({});
    final api = _negotiator(requests, (_) => [_hevc('unexpected', 1920)]);
    addTearDown(api.dispose);
    await expectLater(
      negotiateMobileSource(api, _movie, capabilities: unverified),
      throwsA(isA<JellyfinApiException>()),
    );
    expect(_advertisedVideo(requests.single), 'h264');
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(unverified.checked, isEmpty);
  });

  test('allowed fallback requests encode rather than copying unsupported HEVC',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (request) => request['EnableDirectPlay'] == true
            ? [
                {
                  ..._hevc('4k', 3840),
                  'TranscodingUrl':
                      '/Videos/movie/master.m3u8?VideoCodec=copy&AudioCodec=copy'
                },
              ]
            : [
                {
                  ..._hevc('4k', 3840),
                  'TranscodingUrl':
                      '/Videos/movie/master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false'
                },
              ]);
    addTearDown(api.dispose);
    final source = await negotiateMobileSource(api, _movie,
        capabilities: _Caps({'main 10'}),
        mode: MobileSourceMode.originalPreferred);
    expect(requests, hasLength(2));
    expect(requests.last['AllowVideoStreamCopy'], isFalse);
    expect(source.delivery, VideoDelivery.videoTranscode);
  });

  for (final (codec, profile, mode, bits) in [
    ('vp8', '0', 'vp8', 8),
    ('vp9', 'Profile 0', 'vp9-8', 8),
    ('av1', 'Main', 'av1-10', 10),
  ]) {
    test(
        '$codec is negotiated only when Android confirms the specific SDR stream',
        () async {
      final requests = <Map<String, dynamic>>[];
      final api = _negotiator(
          requests,
          (_) => [
                _extra('too-wide', codec, profile, 3840, bits),
                _extra('fitting', codec, profile, 1920, bits),
              ]);
      addTearDown(api.dispose);
      final source = await negotiateMobileSource(api, _movie,
          capabilities: _Caps({}),
          extraVideo: _ExtraCaps({mode}),
          audio: MobileAudioCapabilities.fromDecoders(['opus']));
      expect(source.plan.mediaSourceId, 'fitting');
      expect(source.delivery, VideoDelivery.directPlay);
      final profiles =
          requests.single['DeviceProfile']['DirectPlayProfiles'] as List;
      final webm = profiles.singleWhere((p) => p['Container'] == 'webm');
      expect(webm['VideoCodec'], codec);
      expect(webm['AudioCodec'], 'opus');
    });
  }

  test(
      'VP9 Profile 2 with unsupported depth and AV1 unknown depth are not inferred',
      () {
    expect(
        extraVideoMode(const MediaTrackInfo(
            type: 'Video', codec: 'vp9', profile: 'Profile 2', bitDepth: 12)),
        isNull);
    expect(
        extraVideoMode(
            const MediaTrackInfo(type: 'Video', codec: 'av1', profile: 'Main')),
        isNull);
  });

  test('decoder JSON only adds real local audio codecs and scopes to container',
      () {
    final caps = MobileAudioCapabilities.fromMpvDecoderList(jsonEncode([
      {'codec': 'ac3', 'driver': 'ac3'},
      {'codec': 'eac3', 'driver': 'eac3'},
      {'codec': 'flac', 'driver': 'flac'},
      {'codec': 'dca', 'driver': 'dca'},
      {
        'codec': 'hevc',
        'description': 'Contains TrueHD in arbitrary description'
      },
      {'driver': 'opus'},
    ]));
    expect(caps.codecs, {'aac', 'ac3', 'eac3', 'flac', 'dts'});
    expect(caps.jellyfinCodecs('mkv').split(','), containsAll(['dts', 'dca']));
    expect(caps.jellyfinCodecs('mp4,m4v').split(','), isNot(contains('dts')));
    expect(
        MobileAudioCapabilities.fromMpvDecoderList('not JSON').codecs, {'aac'});
  });

  for (final codec in ['ac3', 'eac3', 'flac']) {
    test('HEVC and locally supported $codec can direct play MKV in strict mode',
        () async {
      final requests = <Map<String, dynamic>>[];
      final api = _negotiator(
          requests, (_) => [_withAudio(_hevc('supported', 1920), codec)]);
      addTearDown(api.dispose);
      final source = await negotiateMobileSource(
        api,
        _movie,
        capabilities: _Caps({'main 10'}),
        audio: MobileAudioCapabilities.fromDecoders([codec]),
      );
      expect(source.delivery, VideoDelivery.directPlay);
      expect(requests, hasLength(1));
      expect(requests.single['EnableTranscoding'], isFalse);
      final audio = requests.single['DeviceProfile']['DirectPlayProfiles'][0]
          ['AudioCodec'] as String;
      expect(audio.split(','), contains(codec));
    });
  }

  test(
      'strict mode does not silently copy or convert an unsupported selected audio track',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(requests,
        (_) => [_withAudio(_hevc('no-audio-decoder', 1920), 'truehd')]);
    addTearDown(api.dispose);
    await expectLater(
      negotiateMobileSource(api, _movie, capabilities: _Caps({'main 10'})),
      throwsA(isA<JellyfinApiException>()),
    );
    expect(requests, hasLength(1));
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test(
      'original preferred tries server AAC with video copy before using video encode',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (request) => [
              _withAudio(_hevc('source', 1920), 'truehd',
                  url: request['AllowAudioStreamCopy'] == true
                      ? '/Videos/movie/master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false&AudioCodec=aac&AllowAudioStreamCopy=false'
                      : '/Videos/movie/master.m3u8?VideoCodec=copy&AudioCodec=aac&AllowAudioStreamCopy=false'),
            ]);
    addTearDown(api.dispose);
    final source = await negotiateMobileSource(
      api,
      _movie,
      mode: MobileSourceMode.originalPreferred,
      capabilities: _Caps({'main 10'}),
    );
    expect(requests, hasLength(2));
    expect(requests.last['AllowAudioStreamCopy'], isFalse);
    expect(requests.last['AllowVideoStreamCopy'], isTrue);
    expect(source.delivery, VideoDelivery.audioTranscode);
    expect(source.resume, _resume);
  });

  test('rejects a fallback URL that still copies the unsupported audio',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _negotiator(
        requests,
        (_) => [
              _withAudio(_hevc('source', 1920), 'truehd',
                  url:
                      '/Videos/movie/master.m3u8?VideoCodec=copy&AudioCodec=copy'),
            ]);
    addTearDown(api.dispose);
    await expectLater(
        negotiateMobileSource(api, _movie,
            mode: MobileSourceMode.originalPreferred,
            capabilities: _Caps({'main 10'})),
        throwsA(isA<JellyfinApiException>()));
    expect(requests, hasLength(2));
  });

  test(
    'negotiation keeps strict default and sends cap only for smooth',
    () async {
      final requests = <http.Request>[];
      final api = JellyfinApi(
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
      await negotiateMobileSource(api, _movie, capabilities: _Caps({}));
      await negotiateMobileSource(api, _movie,
          mode: MobileSourceMode.smooth, capabilities: _Caps({}));
      final strict = jsonDecode(requests.first.body) as Map<String, dynamic>;
      final smooth = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(strict['EnableTranscoding'], isFalse);
      expect(strict['EnableDirectStream'], isFalse);
      expect(strict['DeviceProfile']['TranscodingProfiles'], isEmpty);
      expect(smooth['EnableTranscoding'], isTrue);
      expect(smooth['AllowVideoStreamCopy'], isTrue);
      expect(smooth['MaxStreamingBitrate'], 12000000);
      expect(smooth['DeviceProfile']['MaxStreamingBitrate'], 12000000);
      expect(smooth['DeviceProfile']['MaxStaticBitrate'], 12000000);
      expect(
        requests.last.url.queryParameters['MaxStreamingBitrate'],
        '12000000',
      );
      expect(requests.last.url.queryParameters['StartTimeTicks'], '900000000');
    },
  );
}

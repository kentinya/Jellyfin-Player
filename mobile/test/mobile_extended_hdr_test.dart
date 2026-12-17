import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr10_trial.dart';
import 'package:jellyfin_cinema_mobile/mobile_native_hdr.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const movie = JellyfinItem(
    id: 'hdr',
    name: 'HDR',
    type: 'Movie',
    playbackPositionTicks: 210000000,
    runTimeTicks: 6000000000);

class _Hevc implements MobileVideoCapabilities {
  @override
  Future<Set<String>> hevcProfiles() async => {'main 10'};
  @override
  Future<bool> supportsHevc(MediaTrackInfo video) async => true;
}

class _Hdr10Display implements MobileHdr10Capabilities {
  const _Hdr10Display();
  @override
  Future<bool> displaySupportsHdr10() async => true;
  @override
  Future<bool> supportsHdr10Video(MediaTrackInfo video) async => true;
}

class _Extra implements MobileExtraVideoCapabilities {
  const _Extra(this.values);
  final Set<String> values;
  @override
  Future<Set<String>> modes() async => values;
  @override
  Future<bool> supports(MediaTrackInfo video) async => true;
}

class _NoHevc implements MobileVideoCapabilities {
  const _NoHevc();
  @override
  Future<Set<String>> hevcProfiles() async => const {};
  @override
  Future<bool> supportsHevc(MediaTrackInfo video) async => false;
}

class _Formats implements MobileHdrFormatCapabilities {
  _Formats(this.initial,
      {this.next,
      this.decoders = const {
        MobileHdrFormat.hdr10,
        MobileHdrFormat.hdr10Plus,
        MobileHdrFormat.hlg,
      }});
  final Set<int> initial;
  final Set<int>? next;
  final Set<MobileHdrFormat> decoders;
  final checks = <MobileHdrFormat>[];
  int displays = 0;
  @override
  Future<Set<int>> displayTypes() async =>
      displays++ == 0 ? initial : next ?? initial;
  @override
  Future<bool> supports(MobileHdrFormat format, MediaTrackInfo track) async {
    checks.add(format);
    expect(track.width, 3840);
    expect(track.frameRate, 23.976);
    return decoders.contains(format);
  }
}

Map<String, Object?> _fixture(String range,
        {int? dv,
        int? compatibility,
        bool enhancement = false,
        String? transfer,
        String? name}) =>
    {
      'Type': 'Video',
      'Codec': 'hevc',
      'Profile': 'Main 10',
      'Width': 3840,
      'Height': 2160,
      'AverageFrameRate': 23.976,
      'BitDepth': 10,
      'VideoRangeType': range,
      'ColorPrimaries': 'bt2020',
      if (transfer != null) 'ColorTransfer': transfer,
      if (name != null) 'DisplayTitle': name,
      if (dv != null) ...{
        'DvProfile': dv,
        'DvLevel': 6,
        'BlPresentFlag': 1,
        'RpuPresentFlag': 1,
        'ElPresentFlag': enhancement ? 1 : 0,
        'DvBlSignalCompatibilityId': compatibility,
      },
    };

JellyfinApi _api(
  Map<String, Object?> metadata,
  List<Map<String, dynamic>> requests, {
  bool compatible = false,
  bool realTranscode = true,
}) =>
    JellyfinApi(client: MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      requests.add(body);
      return http.Response(
          jsonEncode({
            'MediaSources': [
              {
                'Id': 'version',
                'Container': 'mkv',
                'SupportsDirectPlay': true,
                if (compatible && body['EnableTranscoding'] == true) ...{
                  'TranscodingUrl': realTranscode
                      ? '/Videos/hdr/master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false'
                      : '/Videos/hdr/master.m3u8?VideoCodec=copy&AudioCodec=copy',
                  'TranscodingSubProtocol': 'hls',
                },
                'MediaStreams': [
                  metadata,
                  {'Type': 'Audio', 'Codec': 'aac', 'Index': 1}
                ],
              }
            ]
          }),
          200);
    }))
      ..restoreSession(
          serverUrl: 'https://example.test',
          savedToken: 'token',
          savedUserId: 'owner',
          savedUsername: 'owner');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (label, displayTypes, metadata, decoders, expected) in [
    ('Flip4 HDR10', {2, 3, 4}, _fixture('HDR10'),
      {MobileHdrFormat.hdr10}, MobileHdrFormat.hdr10),
    ('Flip4 HDR10+', {2, 3, 4}, _fixture('HDR10Plus'),
      {MobileHdrFormat.hdr10Plus}, MobileHdrFormat.hdr10Plus),
    ('Flip4 HLG', {2, 3, 4}, _fixture('HLG'),
      {MobileHdrFormat.hlg}, MobileHdrFormat.hlg),
    ('Flip4 Dolby P8.1 HDR10 base', {2, 3, 4},
      _fixture('DOVIWithHDR10', dv: 8, compatibility: 1),
      {MobileHdrFormat.hdr10}, MobileHdrFormat.hdr10),
    ('Pad 7 Ultra HDR10+', {1, 2, 4}, _fixture('HDR10Plus'),
      {MobileHdrFormat.hdr10Plus}, MobileHdrFormat.hdr10Plus),
    ('Pad 7 Ultra Dolby P5 with exact codec capability injected', {1, 2, 4},
      _fixture('DOVI', dv: 5, compatibility: 0),
      {MobileHdrFormat.dolby5}, MobileHdrFormat.dolby5),
  ]) {
    test('$label mocked playback negotiation', () async {
      final requests = <Map<String, dynamic>>[];
      final api = _api(metadata, requests);
      addTearDown(api.dispose);
      final source = await negotiateMobileSource(
        api, movie,
        capabilities: _Hevc(),
        hdr10: const _Hdr10Display(),
        extendedHdr: _Formats(displayTypes, decoders: decoders),
      );
      expect(source.hdrRoute?.output, expected);
      expect(source.delivery, VideoDelivery.directPlay);
      expect(requests.single['EnableTranscoding'], isFalse);
    });
  }

  test('Pad 7 Ultra display flag alone does not admit Dolby P5', () async {
    final api = _api(_fixture('DOVI', dv: 5, compatibility: 0), []);
    addTearDown(api.dispose);
    await expectLater(
      negotiateMobileSource(api, movie, capabilities: _Hevc(),
          hdr10: const _Hdr10Display(), extendedHdr: _Formats({1, 2, 4})),
      throwsA(isA<JellyfinApiException>()),
    );
  });

  test('SDR display can use the original HDR base without requesting transcode',
      () async {
    for (final (metadata, expected) in [
      (_fixture('HDR10'), MobileHdrFormat.hdr10),
      (_fixture('HDR10Plus'), MobileHdrFormat.hdr10),
      (_fixture('HLG', transfer: 'arib-std-b67'), MobileHdrFormat.hlg),
      (
        _fixture('DOVIWithEL', dv: 7, compatibility: 6, enhancement: true),
        MobileHdrFormat.hdr10
      ),
      (
        _fixture('DOVIWithHDR10', dv: 8, compatibility: 1),
        MobileHdrFormat.hdr10
      ),
      (
        _fixture('DOVIWithHLG',
            dv: 8, compatibility: 4, transfer: 'arib-std-b67'),
        MobileHdrFormat.hlg
      ),
    ]) {
      final requests = <Map<String, dynamic>>[];
      final source = await negotiateMobileSource(
        _api(metadata, requests),
        movie,
        capabilities: _Hevc(),
        extendedHdr: _Formats({}),
        allowLocalHdrToneMap: true,
      );
      expect(source.delivery, VideoDelivery.directPlay, reason: '$metadata');
      expect(source.engineStart, const Duration(seconds: 21));
      expect(source.hdrRoute?.output, expected);
      expect(source.hdrRoute?.toneMapToSdr, isTrue);
      expect(source.hdrRoute?.usesMedia3, isFalse);
      expect(
          canTryNativeHdr(
              delivery: source.delivery,
              tracks: source.plan.tracks,
              route: source.hdrRoute),
          isFalse);
      expect(requests, hasLength(1));
      expect(requests.single['EnableTranscoding'], isFalse);
    }
  });

  test('local SDR mode does not displace a verified matching HDR output',
      () async {
    final requests = <Map<String, dynamic>>[];
    final source = await negotiateMobileSource(
        _api(_fixture('DOVIWithHDR10', dv: 8, compatibility: 1), requests),
        movie,
        capabilities: _Hevc(),
        extendedHdr: _Formats({1, 2}, decoders: {MobileHdrFormat.dolby8}),
        allowLocalHdrToneMap: true);
    expect(source.hdrRoute?.usesMedia3, isTrue);
    expect(source.hdrRoute?.toneMapToSdr, isFalse);
  });

  test('AV1 and VP9 can use a verified 10-bit local mapping path', () async {
    for (final (codec, range, modes, patch, base) in [
      ('av1', 'HDR10', {'av1-hdr10'}, 'Main', MobileHdrFormat.hdr10),
      ('vp9', 'HLG', {'vp9-hlg'}, 'Profile 2', MobileHdrFormat.hlg),
    ]) {
      final requests = <Map<String, dynamic>>[];
      final meta = {..._fixture(range), 'Codec': codec, 'Profile': patch};
      final source = await negotiateMobileSource(
        _api(meta, requests),
        movie,
        capabilities: const _NoHevc(),
        extraVideo: _Extra(modes),
        extendedHdr: _Formats({}),
        allowLocalHdrToneMap: true,
      );
      expect(source.delivery, VideoDelivery.directPlay);
      expect(source.hdrRoute?.output, base);
      expect(source.hdrRoute?.toneMapToSdr, isTrue);
    }
  });

  test(
      'a failed local mapping can ask for real conversion only in compatibility policy',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _api(_fixture('HDR10'), requests, compatible: true);
    final source = await negotiateMobileSource(
      api,
      movie,
      mode: MobileSourceMode.originalPreferred,
      capabilities: _Hevc(),
      extendedHdr: _Formats({2}),
      allowLocalHdrToneMap: true,
      sdrCompatibilityOnly: true,
    );
    expect(source.delivery, VideoDelivery.videoTranscode);
    expect(source.hdrRoute, isNull);
  });

  test('SDR local mapping does not invent a compatible Dolby P5 base',
      () async {
    final requests = <Map<String, dynamic>>[];
    final api = _api(_fixture('DOVI', dv: 5, compatibility: 0), requests);
    await expectLater(
        negotiateMobileSource(
          api,
          movie,
          capabilities: _Hevc(),
          extendedHdr: _Formats({}),
          allowLocalHdrToneMap: true,
        ),
        throwsA(isA<JellyfinApiException>()));
    expect(requests.single['EnableTranscoding'], isFalse);
    final codec =
        (requests.single['DeviceProfile'] as Map)['CodecProfiles'] as List;
    expect(
        codec
            .whereType<Map>()
            .where((m) => m['Codec'] == 'hevc')
            .single
            .toString()
            .contains('SDR|HDR10|DOVI|'),
        isFalse);
  });

  final paths = [
    (
      'HDR10+',
      _fixture('HDR10Plus'),
      {4},
      MobileHdrSourceKind.hdr10Plus,
      MobileHdrFormat.hdr10Plus,
      false
    ),
    (
      'HDR10+ static fallback',
      _fixture('HDR10Plus'),
      {2},
      MobileHdrSourceKind.hdr10Plus,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'HLG without optional transfer string',
      _fixture('HLG'),
      {3},
      MobileHdrSourceKind.hlg,
      MobileHdrFormat.hlg,
      false
    ),
    (
      'P7 MEL',
      _fixture('DOVIWithEL',
          dv: 7,
          compatibility: 6,
          enhancement: true,
          transfer: 'smpte2084',
          name: 'MEL'),
      {2},
      MobileHdrSourceKind.dv7,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'P7 FEL',
      _fixture('DOVIWithEL',
          dv: 7,
          compatibility: 6,
          enhancement: true,
          transfer: 'smpte2084',
          name: 'FEL'),
      {2},
      MobileHdrSourceKind.dv7,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'P8.1',
      _fixture('DOVIWithHDR10', dv: 8, compatibility: 1),
      {2},
      MobileHdrSourceKind.dv81,
      MobileHdrFormat.hdr10,
      true
    ),
    (
      'P8.4',
      _fixture('DOVIWithHLG', dv: 8, compatibility: 4),
      {3},
      MobileHdrSourceKind.dv84,
      MobileHdrFormat.hlg,
      true
    ),
  ];
  for (final (label, metadata, screen, kind, output, base) in paths) {
    test('$label negotiates only its verified intended path', () async {
      final requests = <Map<String, dynamic>>[];
      final caps = _Formats(screen);
      final source = await negotiateMobileSource(
          _api(metadata, requests), movie,
          capabilities: _Hevc(), extendedHdr: caps);
      expect(requests, hasLength(1));
      expect(requests.single['EnableTranscoding'], isFalse);
      expect(source.delivery, VideoDelivery.directPlay);
      expect(source.engineStart, const Duration(seconds: 21));
      expect(source.hdrRoute?.source, kind);
      expect(source.hdrRoute?.output, output);
      expect(source.hdrRoute?.baseLayer, base);
      expect(caps.checks, [output]);
      expect(caps.displays, 2);
      expect(
          canTryNativeHdr(
            delivery: source.delivery,
            tracks: source.plan.tracks,
            route: source.hdrRoute,
          ),
          isTrue);
    });
  }

  test('P5 has no compatible base layer; server encode only when allowed',
      () async {
    final metadata = _fixture('DOVI', dv: 5, compatibility: 0);
    final requests = <Map<String, dynamic>>[];
    final caps = _Formats({1, 2, 3, 4});
    await expectLater(
        negotiateMobileSource(_api(metadata, requests), movie,
            capabilities: _Hevc(), extendedHdr: caps),
        throwsA(isA<JellyfinApiException>()));
    expect(caps.checks, [MobileHdrFormat.dolby5]);
    expect(requests.single['EnableTranscoding'], isFalse);
    requests.clear();
    final converted = await negotiateMobileSource(
      _api(metadata, requests, compatible: true),
      movie,
      mode: MobileSourceMode.originalPreferred,
      capabilities: _Hevc(),
      extendedHdr: caps,
    );
    expect(converted.delivery, VideoDelivery.videoTranscode);
    expect(converted.hdrRoute, isNull);
    expect(requests, isNotEmpty);
  });

  test('P5 is not passed through a server link that only copies video',
      () async {
    await expectLater(
        negotiateMobileSource(
          _api(_fixture('DOVI', dv: 5, compatibility: 0), [],
              compatible: true, realTranscode: false),
          movie,
          mode: MobileSourceMode.originalPreferred,
          capabilities: _Hevc(),
          extendedHdr: _Formats({1, 2}),
        ),
        throwsA(isA<JellyfinApiException>()));
  });

  test('P5 uses Dolby Media3 only when exact hardware and screen qualify',
      () async {
    final metadata = _fixture('DOVI', dv: 5, compatibility: 0);
    final requests = <Map<String, dynamic>>[];
    final result = await negotiateMobileSource(
      _api(metadata, requests),
      movie,
      capabilities: _Hevc(),
      extendedHdr: _Formats({1}, decoders: {MobileHdrFormat.dolby5}),
    );
    expect(result.hdrRoute?.usesMedia3, isTrue);
    expect(result.hdrRoute?.output, MobileHdrFormat.dolby5);
    expect(requests, hasLength(1));
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(
        canTryNativeHdr(
          delivery: result.delivery,
          route: result.hdrRoute,
          tracks: result.plan.tracks,
        ),
        isFalse);
    await expectLater(
        negotiateMobileSource(
          _api(metadata, []),
          movie,
          capabilities: _Hevc(),
          allowNativeDolby: false,
          extendedHdr: _Formats({1}, decoders: {MobileHdrFormat.dolby5}),
        ),
        throwsA(isA<JellyfinApiException>()));
  });

  test('P7 cannot borrow a P5/P8 decoder; exact P7 may try native', () async {
    final metadata = _fixture('DOVIWithEL',
        dv: 7, compatibility: 6, enhancement: true, transfer: 'smpte2084');
    final caps = _Formats({
      1,
      2
    }, decoders: {
      MobileHdrFormat.dolby5,
      MobileHdrFormat.dolby8,
      MobileHdrFormat.hdr10,
    });
    final base = await negotiateMobileSource(_api(metadata, []), movie,
        capabilities: _Hevc(), extendedHdr: caps);
    expect(caps.checks, [MobileHdrFormat.dolby7, MobileHdrFormat.hdr10]);
    expect(base.hdrRoute?.baseLayer, isTrue);
    final native = await negotiateMobileSource(_api(metadata, []), movie,
        capabilities: _Hevc(),
        extendedHdr: _Formats({1}, decoders: {MobileHdrFormat.dolby7}));
    expect(native.hdrRoute?.usesMedia3, isTrue);
    expect(native.hdrRoute?.output.dolbyProfile, 7);
  });

  test('P8.4 prefers native Dolby, then carries its HLG base if disabled',
      () async {
    final metadata = _fixture('DOVIWithHLG', dv: 8, compatibility: 4);
    final formats = {MobileHdrFormat.dolby8, MobileHdrFormat.hlg};
    final direct = await negotiateMobileSource(
      _api(metadata, []),
      movie,
      capabilities: _Hevc(),
      extendedHdr: _Formats({1, 3}, decoders: formats),
    );
    expect(direct.hdrRoute?.output, MobileHdrFormat.dolby8);
    final fallback = await negotiateMobileSource(
      _api(metadata, []),
      movie,
      capabilities: _Hevc(),
      allowNativeDolby: false,
      extendedHdr: _Formats({1, 3}, decoders: formats),
    );
    expect(fallback.hdrRoute?.output, MobileHdrFormat.hlg);
    expect(fallback.hdrRoute?.baseLayer, isTrue);
  });

  test('P8.2 can use its genuine SDR base even when no HDR type is reported',
      () async {
    final metadata = {
      ..._fixture('DOVIWithSDR', dv: 8, compatibility: 2, transfer: 'bt709'),
      'ColorPrimaries': 'bt709',
    };
    final requests = <Map<String, dynamic>>[];
    final result = await negotiateMobileSource(_api(metadata, requests), movie,
        capabilities: _Hevc(),
        extendedHdr: _Formats({}, decoders: {MobileHdrFormat.sdrBase}));
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.hdrRoute?.output, MobileHdrFormat.sdrBase);
    expect(result.hdrRoute?.baseLayer, isTrue);
    expect(result.hdrRoute?.usesMedia3, isFalse);
    expect(result.plan.videoTrack?.hdrLabel, 'Dolby Vision P8.2');
    expect(requests.single['EnableTranscoding'], isFalse);
    expect(
        hdrSourceKind(MediaTrackInfo.fromJson({
          ...metadata,
          'ColorTransfer': 'smpte2084',
        })),
        isNull);
  });

  test(
      'P8.2 can use Media3 on a Dolby device and fall back without server encoding',
      () async {
    final metadata =
        _fixture('DOVIWithSDR', dv: 8, compatibility: 2, transfer: 'bt709');
    final caps = _Formats({1},
        decoders: {MobileHdrFormat.dolby8, MobileHdrFormat.sdrBase});
    final native = await negotiateMobileSource(_api(metadata, []), movie,
        capabilities: _Hevc(), extendedHdr: caps);
    expect(native.hdrRoute?.output, MobileHdrFormat.dolby8);
    final fallback = await negotiateMobileSource(_api(metadata, []), movie,
        capabilities: _Hevc(), extendedHdr: caps, allowNativeDolby: false);
    expect(fallback.hdrRoute?.output, MobileHdrFormat.sdrBase);
    expect(fallback.delivery, VideoDelivery.directPlay);
  });

  for (final (codec, range, screen, support, desired) in [
    ('av1', 'HDR10', {2}, 'av1-hdr10', MobileHdrFormat.hdr10),
    ('av1', 'HDR10Plus', {4}, 'av1-hdr10plus', MobileHdrFormat.hdr10Plus),
    ('av1', 'HLG', {3}, 'av1-hlg', MobileHdrFormat.hlg),
    ('vp9', 'HDR10', {2}, 'vp9-hdr10', MobileHdrFormat.hdr10),
    ('vp9', 'HDR10Plus', {2, 4}, 'vp9-hdr10', MobileHdrFormat.hdr10),
    ('vp9', 'HLG', {3}, 'vp9-hlg', MobileHdrFormat.hlg),
  ]) {
    test('$codec $range is negotiated and uses its own HDR renderer', () async {
      final requests = <Map<String, dynamic>>[];
      final caps = _Formats(screen);
      final meta = {
        ..._fixture(range),
        'Codec': codec,
        'Profile': codec == 'av1' ? 'Main' : 'Profile 2',
      };
      final selected = await negotiateMobileSource(
        _api(meta, requests),
        movie,
        capabilities: const _NoHevc(),
        extraVideo: _Extra({support}),
        extendedHdr: caps,
      );
      expect(selected.delivery, VideoDelivery.directPlay);
      expect(selected.hdrRoute?.output, desired);
      expect(caps.checks, [desired]);
      expect(caps.displays, 2);
      expect(
          canTryNativeHdr(
            delivery: selected.delivery,
            tracks: selected.plan.tracks,
            route: selected.hdrRoute,
          ),
          isTrue);
      final profiles =
          requests.single['DeviceProfile']['CodecProfiles'] as List;
      final entry =
          profiles.cast<Map>().singleWhere((item) => item['Codec'] == codec);
      final condition = (entry['Conditions'] as List)
          .cast<Map>()
          .singleWhere((item) => item['Property'] == 'VideoRangeType');
      expect((condition['Value'] as String).split('|'), contains(range));
    });
  }

  test('VP9 10-bit SDR capability cannot substitute for an HDR decoder',
      () async {
    final video = {
      ..._fixture('HDR10'),
      'Codec': 'vp9',
      'Profile': 'Profile 2'
    };
    await expectLater(
        negotiateMobileSource(
          _api(video, []),
          movie,
          capabilities: const _NoHevc(),
          extraVideo: const _Extra({'vp9-10'}),
          extendedHdr: _Formats({2}, decoders: {}),
        ),
        throwsA(isA<JellyfinApiException>()));
  });

  test('HDR10+ display does not substitute for the matching decoder', () async {
    final caps = _Formats({4, 2}, decoders: {MobileHdrFormat.hdr10});
    final source = await negotiateMobileSource(
        _api(_fixture('HDR10Plus'), []), movie,
        capabilities: _Hevc(), extendedHdr: caps);
    expect(caps.checks, [MobileHdrFormat.hdr10Plus, MobileHdrFormat.hdr10]);
    expect(source.hdrRoute?.output, MobileHdrFormat.hdr10);
    expect(source.hdrRoute?.baseLayer, isTrue);
  });

  test('P8.4 is never treated as PQ, nor is contradictory metadata trusted',
      () async {
    final metadata = _fixture('DOVIWithHLG', dv: 8, compatibility: 4);
    await expectLater(
        negotiateMobileSource(_api(metadata, []), movie,
            capabilities: _Hevc(), extendedHdr: _Formats({2})),
        throwsA(isA<JellyfinApiException>()));
    expect(
        hdrSourceKind(MediaTrackInfo.fromJson(
            {...metadata, 'ColorTransfer': 'smpte2084'})),
        isNull);
    expect(
        hdrSourceKind(MediaTrackInfo.fromJson(
            {...metadata, 'DvBlSignalCompatibilityId': 1})),
        isNull);
  });

  test('display change invalidates a verified extended HDR route', () async {
    final caps = _Formats({3}, next: {2});
    await expectLater(
        negotiateMobileSource(_api(_fixture('HLG'), []), movie,
            capabilities: _Hevc(), extendedHdr: caps),
        throwsA(isA<JellyfinApiException>()));
    expect(caps.displays, 2);
  });
}

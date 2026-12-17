import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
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

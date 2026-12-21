import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_software_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_recovery.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const _inventory = r'''[
  {"codec":"av1","driver":"libdav1d"},
  {"codec":"hevc","driver":"hevc"},
  {"codec":"h264","driver":"h264"},
  {"codec":"vp9","driver":"vp9"},
  {"codec":"mpeg1video","driver":"mpeg1video"},
  {"codec":"mpeg2video","driver":"mpeg2video"},
  {"codec":"mpeg4","driver":"mpeg4"},
  {"codec":"prores","driver":"prores"},
  {"codec":"vc1","driver":"vc1"},
  {"codec":"wmv2","driver":"wmv2"},
  {"codec":"theora","driver":"theora"},
  {"codec":"rv20","driver":"rv20"},
  {"codec":"prores_raw","driver":"prores_raw"},
  {"codec":"vp8","driver":"vp8_mediacodec"},
  {"codec":"vvc","driver":"vvc"}
]''';
MobileSoftwareVideo software({bool lowRam = false, int cores = 6}) =>
    MobileSoftwareVideo.fromInventory(
      _inventory,
      cores: cores,
      totalBytes: 4 * 1024 * 1024 * 1024,
      lowRam: lowRam,
    );

const _movie = JellyfinItem(
    id: 'original',
    name: 'Test',
    type: 'Movie',
    playbackPositionTicks: 210000000,
    runTimeTicks: 6000000000);

class _Hardware
    implements MobileVideoCapabilities, MobileExtraVideoCapabilities {
  const _Hardware({this.hevc = false, this.vp9 = false});
  final bool hevc, vp9;
  @override
  Future<Set<String>> hevcProfiles() async => hevc ? {'main 10'} : {};
  @override
  Future<bool> supportsHevc(MediaTrackInfo video) async => hevc;
  @override
  Future<Set<String>> modes() async => vp9 ? {'vp9-10'} : {};
  @override
  Future<bool> supports(MediaTrackInfo video) async =>
      vp9 && extraVideoMode(video) == 'vp9-10';
}

class _Hdr10Display implements MobileHdrFormatCapabilities {
  const _Hdr10Display(this.hdr10);
  final bool hdr10;

  @override
  Future<Set<int>> displayTypes() async => hdr10 ? {2} : {};

  @override
  Future<bool> supports(MobileHdrFormat format, MediaTrackInfo track) async =>
      false;
}

Map<String, dynamic> stream({
  String codec = 'hevc',
  String profile = 'Main 10',
  int width = 1920,
  int height = 1080,
  double fps = 24,
  int depth = 10,
  String range = 'SDR',
}) =>
    {
      'Type': 'Video',
      'Codec': codec,
      'Profile': profile,
      'VideoRangeType': range,
      'Width': width,
      'Height': height,
      'BitDepth': depth,
      'AverageFrameRate': fps,
    };

JellyfinApi _api(
  Map<String, dynamic> video,
  List<Map<String, dynamic>> requests, {
  bool compatible = false,
  String container = 'mkv',
}) =>
    JellyfinApi(client: MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      requests.add(body);
      return http.Response(
          jsonEncode({
            'MediaSources': [
              {
                'Id': 'one',
                'Container': container,
                'SupportsDirectPlay': body['EnableDirectPlay'] == true,
                if (compatible && body['EnableTranscoding'] == true)
                  'TranscodingUrl':
                      '/Videos/original/master.m3u8?VideoCodec=h264&AllowVideoStreamCopy=false',
                'TranscodingSubProtocol': 'hls',
                'MediaStreams': [
                  video,
                  {'Type': 'Audio', 'Codec': 'aac'}
                ],
              }
            ]
          }),
          200);
    }))
      ..restoreSession(
          serverUrl: 'https://example.test',
          savedToken: 'demo',
          savedUserId: 'owner',
          savedUsername: 'owner');

void main() {
  test('explicit dav1d selection requires the real software decoder', () {
    expect(MobileSoftwareVideo.hasDav1d(_inventory), isTrue);
    expect(MobileSoftwareVideo.hasDav1d(
      '[{"codec":"av1","driver":"av1_mediacodec"}]',
    ), isFalse);
    expect(MobileSoftwareVideo.hasDav1d('invalid'), isFalse);
  });

  test('software negotiation includes fallback codecs without changing inventory', () {
    final first = MobileSoftwareVideo.fromInventory(
      '[{"codec":"h264","driver":"h264"}]',
      cores: 1, totalBytes: 0, lowRam: true,
    );
    final fallback = MobileSoftwareVideo.fromInventory(
      '[{"codec":"hevc","driver":"hevc"},{"codec":"vp9","driver":"vp9"}]',
      cores: 1, totalBytes: 0, lowRam: true,
    );
    expect(first.withFallback(fallback).codecs, {'h264', 'hevc', 'vp9'});
    expect(first.codecs, {'h264'});
    expect(fallback.codecs, {'hevc', 'vp9'});
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  test('manual software has no size veto and no server conversion', () async {
    final request = <Map<String, dynamic>>[];
    final track = stream(width: 3840, height: 2160, fps: 60);
    expect(software().allows(MediaTrackInfo.fromJson(track)), isTrue);
    final result = await negotiateMobileSource(
      _api(track, request), _movie,
      software: software(),
      manualSoftware: true,
      mediaSourceId: 'one',
      resumeAt: const Duration(seconds: 90),
      capabilities: const _Hardware(),
      extraVideo: const _Hardware(),
    );
    expect(result.softwareDecode, isTrue);
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.resume, const Duration(seconds: 90));
    expect(request.single['EnableTranscoding'], isFalse);
  });

  test('manual 4K HDR software chooses a declared HDR10 base for SDR', () async {
    final request = <Map<String, dynamic>>[];
    final source = await negotiateMobileSource(
      _api(stream(width: 3840, height: 2160, range: 'HDR10'), request),
      _movie,
      software: software(),
      manualSoftware: true,
      allowLocalHdrToneMap: true,
      capabilities: const _Hardware(),
      extraVideo: const _Hardware(),
    );
    expect(source.softwareDecode, isTrue);
    expect(source.hdrRoute?.toneMapToSdr, isTrue);
    expect(request.single['EnableTranscoding'], isFalse);
  });

  test('real mpv driver names exclude hardware wrappers and unknown codecs',
      () {
    final caps = software();
    expect(caps.codecs, {
      'av1', 'hevc', 'h264', 'vp9', 'mpeg1video', 'mpeg2video', 'mpeg4',
      'prores', 'vc1', 'wmv2', 'theora', 'rv20',
    });
    expect(software(lowRam: true).codecs, caps.codecs);
    expect(software(cores: 2).codecs, caps.codecs);
  });

  test('ProRes SDR and HDR10 use the original with an available mpv decoder',
      () async {
    final sdr = stream(codec: 'prores', profile: 'HQ', width: 720, height: 486);
    final hdr = {
      ...stream(codec: 'prores', width: 3840, height: 2160, range: 'HDR10'),
      'ColorTransfer': 'smpte2084',
      'ColorPrimaries': 'bt2020',
    };
    Future<MobileVideoSource> negotiate(
      Map<String, dynamic> video, {
      bool hdr10 = true,
      bool mpv = true,
      bool manual = true,
    }) async {
      final requests = <Map<String, dynamic>>[];
      final api = _api(video, requests);
      addTearDown(api.dispose);
      final result = await negotiateMobileSource(api, _movie,
          useFixedOriginalProfile: true,
          capabilities: const _Hardware(),
          extraVideo: const _Hardware(),
          software: software(),
          extendedHdr: _Hdr10Display(hdr10),
          mpvSoftwareCodecs: mpv ? const {'prores'} : const {},
          manualSoftware: manual,
          media3Software: manual);
      expect(requests.single['EnableTranscoding'], isFalse);
      return result;
    }

    for (final video in [sdr, hdr]) {
      final result = await negotiate(video);
      expect(result.delivery, VideoDelivery.directPlay);
      expect(result.softwareDecode, isTrue);
      if (video == hdr) {
        expect(result.hdrRoute?.source, MobileHdrSourceKind.hdr10);
        expect(result.hdrRoute?.output, MobileHdrFormat.hdr10);
        expect(result.hdrRoute?.localProcessed, isTrue);
      } else {
        expect(result.hdrRoute, isNull);
      }
      await expectLater(negotiate(video, mpv: false),
          throwsA(isA<MobileOriginalUnsupported>()));
      await expectLater(negotiate(video, manual: false),
          throwsA(isA<MobileOriginalUnsupported>()));
    }
    await expectLater(negotiate(hdr, hdr10: false),
        throwsA(isA<MobileOriginalUnsupported>()));
    expect(hdrSourceKind(MediaTrackInfo.fromJson({
      ...hdr, 'ColorTransfer': 'arib-std-b67',
    })), isNull);
  });

  test('P10.1 soft playback prefers Media3 when it can use the HDR10 base',
      () async {
    final video = {
      ...stream(codec: 'av1', profile: 'Main', width: 3840, height: 1920,
          range: 'DOVIWithHDR10Plus'),
      'ColorTransfer': 'smpte2084',
      'ColorPrimaries': 'bt2020',
      'DvProfile': 10,
      'DvBlSignalCompatibilityId': 1,
    };
    for (final (media3Av1, mpvAv1) in [
      (true, true), (true, false), (false, true), (false, false),
    ]) {
      final requests = <Map<String, dynamic>>[];
      final api = _api(video, requests);
      addTearDown(api.dispose);
      final attempt = negotiateMobileSource(api, _movie,
          useFixedOriginalProfile: true,
          capabilities: const _Hardware(),
          extraVideo: const _Hardware(),
          extendedHdr: const _Hdr10Display(true),
          manualSoftware: true,
          media3Software: true,
          software: media3Av1 || mpvAv1
              ? software() : const MobileSoftwareVideo.disabled(),
          allowAv1HighSoftware: mpvAv1,
          media3SoftwareCodecs: media3Av1 ? const {'av1'} : const {},
          mpvSoftwareCodecs: mpvAv1 ? const {'av1'} : const {});
      if (!media3Av1 && !mpvAv1) {
        await expectLater(attempt, throwsA(isA<MobileOriginalUnsupported>()));
        continue;
      }
      final source = await attempt;
      expect(source.delivery, VideoDelivery.directPlay);
      expect(source.softwareDecode, isTrue);
      expect(source.hdrRoute?.output, MobileHdrFormat.hdr10);
      expect(source.hdrRoute?.localProcessed, !media3Av1);
      expect(source.hdrRoute?.baseLayer, media3Av1);
      expect(requests.single['EnableTranscoding'], isFalse);
    }
  });

  test('legacy video formats can use their matching mpv decoder',
      () async {
    for (final (codec, container) in [
      ('vc1', 'mkv'), ('wmv2', 'mkv'), ('mpeg1video', 'mpeg'), ('theora', 'ogg'),
      ('rv20', 'rm'),
    ]) {
      final requests = <Map<String, dynamic>>[];
      final video = codec == 'mpeg1video'
          ? stream(codec: codec, profile: '', width: 320, height: 192,
              fps: 29.97, depth: 8)
          : stream(codec: codec, profile: 'Advanced', depth: 8);
      final api = _api(video, requests, container: container);
      addTearDown(api.dispose);
      Future<MobileVideoSource> negotiate({
        required bool manual,
        Set<String> mpvCodecs = const {},
        Set<String> media3Codecs = const {},
      }) => negotiateMobileSource(api, _movie,
          useFixedOriginalProfile: true,
          capabilities: const _Hardware(),
          extraVideo: const _Hardware(),
          software: software(),
          manualSoftware: manual,
          media3Software: manual,
          media3SoftwareCodecs: media3Codecs,
          mpvSoftwareCodecs: mpvCodecs);

      final original = await negotiate(manual: false);
      expect(original.softwareDecode, isFalse);
      final decoded = await negotiate(manual: true, mpvCodecs: {codec});
      expect(decoded.delivery, VideoDelivery.directPlay);
      expect(decoded.url, original.url);
      expect(decoded.softwareDecode, isTrue);
      await expectLater(negotiate(manual: true),
          throwsA(isA<MobileOriginalUnsupported>()));
      if (codec == 'vc1') {
        final systemDecoded = await negotiate(
            manual: true, media3Codecs: {'vc1'});
        expect(systemDecoded.delivery, VideoDelivery.directPlay);
        expect(systemDecoded.softwareDecode, isTrue);
        expect(systemDecoded.url, original.url);
      }
      expect(requests.every((request) => request['EnableTranscoding'] == false),
          isTrue);
    }
  });

  test('Media3 software negotiation keeps a libmpv-only format eligible',
      () async {
    final requests = <Map<String, dynamic>>[];
    final video = stream(
        codec: 'theora', profile: '', width: 320, height: 180, fps: 29.97,
        depth: 8);
    final api = _api(video, requests, container: 'ogv');
    addTearDown(api.dispose);
    final source = await negotiateMobileSource(api, _movie,
        useFixedOriginalProfile: true,
        manualSoftware: true,
        media3Software: true,
        software: software(),
        media3SoftwareCodecs: const {},
        mpvSoftwareCodecs: const {'theora'});
    expect(source.delivery, VideoDelivery.directPlay);
    expect(source.softwareDecode, isTrue);
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test('software decoder inventory does not veto high resolution or fps', () {
    final caps = software(lowRam: true, cores: 2);
    expect(caps.allows(MediaTrackInfo.fromJson(
      stream(codec: 'av1', profile: 'main', width: 3840, height: 2160,
          fps: 60, range: 'Unknown'),
    )), isTrue);
    expect(caps.allows(MediaTrackInfo.fromJson(stream(range: 'HLG'))), isTrue);
    expect(caps.allows(MediaTrackInfo.fromJson(stream(codec: 'vvc'))), isFalse);
  });

  test('confirmed HEVC hardware wins over the available CPU decoder', () async {
    final requests = <Map<String, dynamic>>[];
    final result = await negotiateMobileSource(_api(stream(), requests), _movie,
        capabilities: const _Hardware(hevc: true),
        extraVideo: const _Hardware(),
        software: software());
    expect(result.softwareDecode, isFalse);
    expect(result.delivery, VideoDelivery.directPlay);
    expect(requests, hasLength(1));
  });

  test('1080p SDR can be played from the same raw file without HEVC hardware',
      () async {
    final requests = <Map<String, dynamic>>[];
    final result = await negotiateMobileSource(_api(stream(), requests), _movie,
        capabilities: const _Hardware(),
        extraVideo: const _Hardware(),
        software: software());
    expect(result.softwareDecode, isTrue);
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.engineStart, const Duration(seconds: 21));
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test('4K HEVC remains eligible for local soft decode when hard is absent', () async {
    final requests = <Map<String, dynamic>>[];
    final result = await negotiateMobileSource(
        _api(stream(width: 3840, height: 2160, fps: 60), requests), _movie,
        capabilities: const _Hardware(),
        extraVideo: const _Hardware(),
        software: software(lowRam: true, cores: 2));
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.softwareDecode, isTrue);
    expect(requests.single['EnableTranscoding'], isFalse);
  });

  test('VP9 Profile 2 SDR uses confirmed 10-bit hardware even at 4K', () async {
    final result = await negotiateMobileSource(
        _api(
            stream(
                codec: 'vp9', profile: 'Profile 2', width: 3840, height: 2160),
            []),
        _movie,
        capabilities: const _Hardware(),
        extraVideo: const _Hardware(vp9: true),
        software: software());
    expect(result.delivery, VideoDelivery.directPlay);
    expect(result.softwareDecode, isFalse);
  });

  test(
      'runtime software reopen is limited to one explicit video decoder failure',
      () {
    final recovery = MobilePlaybackRecovery();
    expect(recovery.observeRuntimeError('MediaCodec hardware decoder failed'),
        isFalse);
    recovery.decodedFrame();
    expect(recovery.observeRuntimeError('HTTP 403 MediaCodec cannot read'),
        isFalse);
    expect(
        recovery.observeRuntimeError(
            'hardware decoder falling back to software decoding'),
        isFalse);
    expect(recovery.observeRuntimeError('MediaCodec audio decoder failed'),
        isFalse);
    expect(recovery.observeRuntimeError('MediaCodec hardware decoder failed'),
        isTrue);
    expect(recovery.pending, isTrue);
    expect(recovery.takeRetry(), isTrue);
    expect(recovery.observeRuntimeError('MediaCodec decoder failed again'),
        isFalse);
  });
}

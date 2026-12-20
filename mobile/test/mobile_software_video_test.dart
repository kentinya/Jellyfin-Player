import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_software_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_recovery.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const _inventory = r'''[
  {"codec":"av1","driver":"libdav1d"},
  {"codec":"hevc","driver":"hevc"},
  {"codec":"h264","driver":"h264"},
  {"codec":"vp9","driver":"vp9"},
  {"codec":"mpeg2video","driver":"mpeg2video"},
  {"codec":"mpeg4","driver":"mpeg4"},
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
}) =>
    JellyfinApi(client: MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      requests.add(body);
      return http.Response(
          jsonEncode({
            'MediaSources': [
              {
                'Id': 'one',
                'Container': 'mkv',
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
    expect(caps.codecs, {'av1', 'hevc', 'h264', 'vp9', 'mpeg2video', 'mpeg4'});
    expect(software(lowRam: true).codecs, caps.codecs);
    expect(software(cores: 2).codecs, caps.codecs);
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
    final recovery = MobileStartupRecovery();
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
    expect(recovery.runtime, isTrue);
    expect(recovery.takeRetry(), isTrue);
    expect(recovery.observeRuntimeError('MediaCodec decoder failed again'),
        isFalse);
  });
}

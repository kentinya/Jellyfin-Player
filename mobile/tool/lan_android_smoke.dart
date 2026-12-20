// CI-only entry point: no user server, credentials, or release output.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:jellyfin_cinema_mobile/mobile_lan_http.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_audio.dart';
import 'package:jellyfin_cinema_mobile/mobile_software_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_session.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_audio_focus.dart';

const _main10 = bool.fromEnvironment('LAN_MAIN10');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const MaterialApp(home: _Probe()));
}

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  final _lan = MobileLanHttp();
  late final _api = JellyfinApi(client: _lan, deviceLabel: 'Android CI');
  late final _session = MobilePlaybackSession(
    Player(configuration: const PlayerConfiguration(logLevel: MPVLogLevel.v)),
    videoAudioFocus: MobileVideoAudioFocus(onPaused: (_) {}),
  );
  late final _player = Player(platformPlayer: _session);
  late final _video = VideoController(
    _session.primary,
    configuration: const VideoControllerConfiguration(hwdec: 'no'),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  Future<void> _run() async {
    var stage = 'LAN authorization';
    StreamSubscription<PlayerLog>? logs;
    final base = Uri.parse('http://10.0.2.2:18189/jellyfin');
    try {
      await _lan.authorize(base);
      debugPrint('CINEMA_LAN_STAGE: LAN authorized');
      stage = 'Jellyfin login';
      mobileLanSessions[_api] = _lan;
      _api.setServer(base.toString());
      await _api.login('ci-viewer', 'ci-fixture');
      debugPrint('CINEMA_LAN_STAGE: login accepted');
      stage = 'PlaybackInfo';
      const item =
          JellyfinItem(id: 'movie', name: 'LAN fixture', type: 'Movie');
      final source = await negotiateMobileSource(
        _api,
        item,
        mode: MobileSourceMode.originalOnly,
        audio: await MobileAudioCapabilities.probe(_session.primary),
        software: await MobileSoftwareVideo.probe(_session.primary),
      );
      debugPrint('CINEMA_LAN_STAGE: original source negotiated');
      stage = 'LAN media relay';
      final media = await MobileLanMedia.resolveVideo(_api, source.url);
      if (!media.relay || media.headers.isNotEmpty) {
        throw StateError('Expected credential-free loopback media');
      }
      stage = 'loopback range request';
      final reader = HttpClient();
      try {
        final request = await reader.getUrl(media.url);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
        final response =
            await request.close().timeout(const Duration(seconds: 8));
        final bytes = await response.expand((data) => data).toList();
        debugPrint(
            'CINEMA_LAN_STAGE: loopback range status ${response.statusCode} bytes ${bytes.length}');
        if (response.statusCode != 206 || bytes.length != 1) {
          throw StateError('Relay failed to deliver the requested byte');
        }
      } finally {
        reader.close(force: true);
      }
      final native = _session.native;
      if (native == null) throw StateError('Native player did not initialize');
      stage = 'native video controller';
      await _video.platform.future.timeout(const Duration(seconds: 10));
      stage = 'mpv restricted options';
      await protectLanMpv(native, hls: media.hls);
      debugPrint('CINEMA_LAN_STAGE: restricted mpv ready');
      logs = _player.stream.log.listen((entry) {
        if (const {'error', 'fatal', 'warn'}.contains(entry.level) ||
            RegExp(r'http|network|demux|open|stream').hasMatch(entry.prefix)) {
          final redacted =
              entry.text.replaceAll(RegExp(r'https?://\S+'), '[fixture URL]');
          debugPrint(
              'CINEMA_LAN_ENGINE: ${entry.prefix} ${entry.level}: $redacted');
        }
      });
      stage = 'decoder open';
      await _session
          .openSource(
            url: media.url,
            headers: media.headers,
            start: Duration.zero,
            lanRelay: media.relay,
            play: true,
          )
          .timeout(const Duration(seconds: 10));
      debugPrint('CINEMA_LAN_STAGE: player open issued');
      stage = 'first video frame';
      await _video.waitUntilFirstFrameRendered
          .timeout(const Duration(seconds: 15));
      final params = _player.state.videoParams;
      if ((params.w ?? 0) != (_main10 ? 1920 : 320) ||
          (params.h ?? 0) != (_main10 ? 960 : 180)) {
        throw StateError('Unexpected decoded video size');
      }
      stage = 'playback clock';
      if (_player.state.position < const Duration(milliseconds: 300)) {
        await _player.stream.position
            .firstWhere((p) => p >= const Duration(milliseconds: 300))
            .timeout(const Duration(seconds: 5));
      }
      debugPrint(
          'CINEMA_LAN_RESULT: PASS ${params.w}x${params.h} and advancing playback clock');
    } on JellyfinApiException catch (e) {
      // Messages are from synthetic CI data only.
      debugPrint('CINEMA_LAN_RESULT: FAIL [$stage] ${e.message}');
    } catch (e) {
      debugPrint('CINEMA_LAN_RESULT: FAIL [$stage] ${e.runtimeType}: $e');
    } finally {
      await logs?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body:
            Center(child: Video(controller: _video, controls: NoVideoControls)),
      );
}

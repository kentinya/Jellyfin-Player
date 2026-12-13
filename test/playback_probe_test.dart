// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/playback_info.dart';
import 'package:jellyfin_universal_player/playback_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';

class _OfflinePlayer extends PlatformPlayer {
  _OfflinePlayer() : super(configuration: const PlayerConfiguration());
}

void main() {
  testWidgets('diagnostic sections render and distinguish an unverified signal',
      (tester) async {
    final api = JellyfinApi(
        client: MockClient((_) async =>
            throw StateError('The offline panel should not request data')));
    final player = Player(platformPlayer: _OfflinePlayer());
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PlaybackInfoPanel(
      player: player,
      api: api,
      plan: const PlaybackPlan(
        item: JellyfinItem(id: 'one', name: 'Movie', type: 'Movie'),
        mediaSourceId: 'original',
        tracks: [
          MediaTrackInfo(
              type: 'Video',
              codec: 'hevc',
              dolbyVisionProfile: 7,
              dvLevel: 6,
              dvBlSignalCompatibilityId: 6,
              colorTransfer: 'smpte2084',
              width: 3840,
              height: 2160)
        ],
      ),
      transcoding: false,
      mode: VideoPlaybackMode.originalPreferred,
    ))));
    expect(find.text('实时播放诊断'), findsOneWidget);
    expect(find.text('原画优先'), findsOneWidget);
    expect(find.text('SOURCE · 原始媒体'), findsOneWidget);
    expect(find.text('Dolby Vision P7 · Level 6'), findsOneWidget);
    final unverified = find.text('未验证（渲染目标不等于显示链路信号）');
    await tester.scrollUntilVisible(unverified, 210,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(unverified, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  test('input HDR and the tone mapping setting do not stand in for output', () {
    const unavailable = PlaybackProbe({
      'video-params/gamma': 'pq',
      'video-target-params/gamma': ' N/A ',
      'tone-mapping': 'auto',
    });
    expect(unavailable.read('video-params/gamma'), 'pq');
    expect(unavailable.renderTransfer, isNull);
    expect(unavailable.read('tone-mapping'), 'auto');
    const mappedToSdr = PlaybackProbe({
      'video-params/gamma': 'pq',
      'video-target-params/gamma': 'srgb',
    });
    expect(mappedToSdr.renderTransfer, 'sRGB');
    expect(
        const PlaybackProbe({'video-target-params/gamma': 'pq'}).renderTransfer,
        'PQ (ST 2084)');
  });

  test('engine output audio is not inferred from input codec or channels', () {
    const missing = PlaybackProbe({
      'audio-codec': 'truehd',
      'audio-params/hr-channels': '7.1',
    });
    expect(missing.audioOutputFormat, isNull);
    const output = PlaybackProbe({
      'audio-codec': 'truehd',
      'audio-out-params/format': 'float',
      'audio-out-params/hr-channels': 'stereo',
    });
    expect(output.audioOutputFormat, 'float · stereo');
  });

  test('rates use bits per second; zero remains a valid performance sample',
      () {
    const sample = PlaybackProbe({
      'cache-speed': '10750000',
      'frame-drop-count': '0',
      'demuxer-cache-duration': '32.41',
    });
    expect(sample.cacheThroughput, '86.0 Mbps');
    expect(sample.read('frame-drop-count'), '0');
    expect(sample.number('demuxer-cache-duration', '秒'), '32.4 秒');
    expect(const PlaybackProbe({'cache-speed': 'NaN'}).cacheThroughput, isNull);
    expect(PlaybackProbe.displayHeadroom(1), isNull);
    expect(PlaybackProbe.displayHeadroom(2.4), '2.40× SDR 白点');
  });
}

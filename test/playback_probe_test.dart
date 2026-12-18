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
  test('exclusive access is opt-in and limited to Windows video', () {
    expect(VideoAudioAccess.shared.shouldRequest(windows: true, isAudio: false),
        isFalse);
    expect(
        VideoAudioAccess.exclusive.shouldRequest(windows: true, isAudio: false),
        isTrue);
    expect(
        VideoAudioAccess.exclusive
            .shouldRequest(windows: false, isAudio: false),
        isFalse);
    expect(
        VideoAudioAccess.exclusive.shouldRequest(windows: true, isAudio: true),
        isFalse);
  });

  test('HDMI passthrough only opts Windows video into known codecs', () {
    expect(
        VideoHdmiPassthrough.request(
            enabled: false, windows: true, isAudio: false),
        isNull);
    expect(
        VideoHdmiPassthrough.request(
            enabled: true, windows: false, isAudio: false),
        isNull);
    expect(
        VideoHdmiPassthrough.request(
            enabled: true, windows: true, isAudio: true),
        isNull);
    expect(
        VideoHdmiPassthrough.request(
            enabled: true, windows: true, isAudio: false),
        'ac3,eac3,truehd,dts-hd');
    expect(VideoHdmiPassthrough.confirmed('truehd, ac3, dts-hd, eac3'), isTrue);
    expect(VideoHdmiPassthrough.confirmed('truehd,ac3'), isFalse);
    expect(VideoHdmiPassthrough.confirmed('ac3,eac3,truehd,dsd'), isFalse);
  });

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

  testWidgets('playback info updates native scaling on the next live sample',
      (tester) async {
    final api = JellyfinApi(
        client: MockClient((_) async => throw StateError('No network')));
    final player = Player(platformPlayer: _OfflinePlayer());
    addTearDown(api.dispose);
    final values = <String, String>{
      'current-vo': 'gpu-next',
      'video-dec-params/w': '1920',
      'video-dec-params/h': '1080',
      'video-out-params/w': '1920',
      'video-out-params/h': '1080',
      'video-out-params/rotate': '0',
      'osd-dimensions/w': '1280',
      'osd-dimensions/h': '800',
      'osd-dimensions/par': '1',
      'osd-dimensions/ml': '0',
      'osd-dimensions/mr': '0',
      'osd-dimensions/mt': '40',
      'osd-dimensions/mb': '40',
    };
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PlaybackInfoPanel(
      player: player,
      api: api,
      plan: null,
      transcoding: false,
      mode: VideoPlaybackMode.originalPreferred,
      nativeSurface: true,
      readProperty: (key) async => values[key] ?? '',
    ))));
    await tester.pump();
    final scrollable = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('播放器缩放'), 180,
        scrollable: scrollable);
    expect(find.text('1280 × 720'), findsOneWidget);
    expect(find.text('缩小'), findsOneWidget);
    values['osd-dimensions/w'] = '1920';
    values['osd-dimensions/h'] = '1160';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('缩小'), findsNothing);
    expect(find.text('1:1'), findsOneWidget);
    values['osd-dimensions/ml'] = '';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('1:1'), findsNothing);
    expect(find.text('未确认'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cadence diagnosis updates when the display refresh changes',
      (tester) async {
    final api = JellyfinApi(
        client: MockClient((_) async => throw StateError('No network')));
    final player = Player(platformPlayer: _OfflinePlayer());
    addTearDown(api.dispose);
    final values = {
      'container-fps': '23.976',
      'estimated-vf-fps': '23.98',
      'display-fps': '59.94',
      'speed': '1',
    };
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PlaybackInfoPanel(
      player: player,
      api: api,
      plan: null,
      transcoding: false,
      mode: VideoPlaybackMode.originalPreferred,
      readProperty: (key) async => values[key] ?? '',
    ))));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('刷新率匹配（按标称帧率与倍速）'), 180,
        scrollable: find
            .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(find.textContaining('接近 3:2 节奏'), findsOneWidget);
    values['display-fps'] = '119.88';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('5× 整数倍匹配'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('performance shows cache waits and resets deltas on source change',
      (tester) async {
    final api = JellyfinApi(
        client: MockClient((_) async => throw StateError('No network')));
    final player = Player(platformPlayer: _OfflinePlayer());
    addTearDown(api.dispose);
    var generation = 1;
    final values = {
      'seeking': 'no',
      'options/demuxer-max-bytes': '201326592',
      'paused-for-cache': 'no',
      'frame-drop-count': '10',
      'decoder-frame-drop-count': '3',
    };
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PlaybackInfoPanel(
      player: player,
      api: api,
      plan: null,
      transcoding: false,
      mode: VideoPlaybackMode.originalPreferred,
      playbackGeneration: () => generation,
      readProperty: (key) async => values[key] ?? '',
    ))));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('新增解码丢帧'), 200,
        scrollable: find
            .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(find.text('未因缓存暂停'), findsOneWidget);
    values['paused-for-cache'] = 'yes';
    values['cache-buffering-state'] = '40';
    values['frame-drop-count'] = '12';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('正在等待缓冲 · 40%'), findsOneWidget);
    expect(find.text('2 帧'), findsOneWidget);
    generation++;
    values['frame-drop-count'] = '30';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('18 帧'), findsNothing);
    expect(find.text('2 帧'), findsNothing);
    await tester.scrollUntilVisible(find.text('内核预读缓存上限'), 100,
        scrollable: find
            .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(find.text('192 MiB'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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

  test('reports PCM even with a TrueHD source and passthrough preference', () {
    const probe = PlaybackProbe({
      'current-ao': 'wasapi',
      'audio-codec': 'truehd',
      'audio-spdif': 'truehd',
      'audio-out-params/format': ' FLOATP ',
      'audio-out-params/hr-channels': 'stereo',
    });
    expect(probe.audioOutputMode, 'PCM');
    expect(probe.audioPassthroughCodec, isNull);
  });

  test('reports bitstream codec without guessing objects or speaker layout',
      () {
    for (final entry in {
      'spdif-truehd': 'Dolby TrueHD',
      'spdif-eac3': 'Dolby Digital Plus',
      'spdif-dtshd': 'DTS-HD',
    }.entries) {
      final probe = PlaybackProbe({
        'current-ao': 'wasapi',
        'audio-out-params/format': entry.key,
        'audio-out-params/hr-channels': '7.1',
      });
      expect(probe.audioOutputMode, '码流直通 · ${entry.value}');
      expect(probe.audioOutputFormat, entry.key);
    }
  });

  test('unknown or null audio output never stands in for PCM', () {
    for (final format in ['', 'n/a', 'spdif-future', 'dsd']) {
      expect(
          PlaybackProbe({
            'audio-codec': 'truehd',
            'audio-out-params/format': format,
          }).audioOutputMode,
          isNull);
    }
    expect(
        const PlaybackProbe({
          'current-ao': 'null',
          'audio-out-params/format': 'float',
        }).audioOutputMode,
        '空输出（无设备）');
  });

  testWidgets('Windows performance shows measured percentages and network speed',
      (tester) async {
    final api = JellyfinApi(client: MockClient((_) async {
      throw StateError('The offline panel should not request data');
    }));
    addTearDown(api.dispose);
    final player = Player(platformPlayer: _OfflinePlayer());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlaybackInfoPanel(
          player: player,
          api: api,
          plan: null,
          transcoding: false,
          mode: VideoPlaybackMode.originalPreferred,
          readPerformance: () async => {'cpuPercent': 12.5, 'gpuPercent': 0},
          readProperty: (key) async => switch (key) {
            'demuxer-via-network' => 'yes',
            'cache-speed' => '10750000',
            _ => '',
          },
        ),
      ),
    ));
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('媒体下载速度'), 240,
        scrollable: list, maxScrolls: 50);
    expect(find.text('CPU 占用（系统）'), findsOneWidget);
    expect(find.text('GPU 占用（最忙引擎）'), findsOneWidget);
    expect(find.text('12.5%'), findsOneWidget);
    expect(find.text('0.0%'), findsOneWidget);
    expect(find.text('86.0 Mbps'), findsOneWidget);
    expect(find.text('缓存读取速率'), findsNothing);
  });

  test('rates use bits per second; zero remains a valid performance sample',
      () {
    const sample = PlaybackProbe({
      'cache-speed': '10750000',
      'frame-drop-count': '0',
      'demuxer-cache-duration': '32.41',
    });
    expect(sample.cacheThroughput, '86.0 Mbps');
    expect(sample.networkCacheThroughput, isNull);
    expect(const PlaybackProbe({
      'cache-speed': '10750000',
      'demuxer-via-network': 'no',
    }).networkCacheThroughput, isNull);
    expect(const PlaybackProbe({
      'cache-speed': '0',
      'demuxer-via-network': 'yes',
    }).networkCacheThroughput, '0.0 Mbps');
    expect(sample.read('frame-drop-count'), '0');
    expect(sample.number('demuxer-cache-duration', '秒'), '32.4 秒');
    expect(const PlaybackProbe({'cache-speed': 'NaN'}).cacheThroughput, isNull);
    expect(PlaybackProbe.displayHeadroom(1), isNull);
    expect(PlaybackProbe.displayHeadroom(2.4), '2.40× SDR 白点');
  });
}

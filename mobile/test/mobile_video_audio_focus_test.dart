import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_session.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_audio_focus.dart';
import 'package:media_kit/media_kit.dart';

class _Engine extends PlatformPlayer {
  _Engine() : super(configuration: const PlayerConfiguration());
  final opens = <bool>[];
  int plays = 0, pauses = 0;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opens.add(play);
    state = state.copyWith(playing: play);
  }

  @override
  Future<void> play() async {
    plays++;
    state = state.copyWith(playing: true);
  }

  @override
  Future<void> pause() async {
    pauses++;
    state = state.copyWith(playing: false);
  }

  @override
  Future<void> stop() => pause();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('test/video_audio_focus');
  final file = Media('https://example.test/video.mkv');
  late MobilePlaybackSession session;
  late _Engine primary;
  late List<MobileVideoAudioPause> notices;
  late List<MethodCall> requests;
  late FutureOr<bool> Function() grant;

  setUp(() {
    notices = [];
    requests = [];
    grant = () => true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      requests.add(call);
      return call.method == 'acquire' ? await grant() : null;
    });
    primary = _Engine();
    session = MobilePlaybackSession(Player(platformPlayer: primary),
        videoAudioFocus:
            MobileVideoAudioFocus(channel: channel, onPaused: notices.add));
  });
  tearDown(() async {
    await session.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> interrupt(int token, String reason) =>
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
            MethodCall('interrupt', {'token': token, 'reason': reason})),
        (_) {},
      );

  test('denied autoplay opens paused and only explicit play retries', () async {
    grant = () => false;
    await session.open(file);
    expect(primary.opens, [false]);
    expect(session.requestedPlaying, false);
    expect(notices, [MobileVideoAudioPause.denied]);
    grant = () => true;
    await session.play(); // A recovery step must not renew play intent.
    expect(primary.plays, 0);
    await session.playFromUser();
    expect(primary.plays, 1);
    expect(
        requests.map((call) => call.method), ['acquire', 'release', 'acquire']);
  });

  test('focus loss/headphone removal pause and stale tokens are ignored',
      () async {
    await session.open(file);
    final first = requests.first.arguments as int;
    await interrupt(first, 'focus');
    expect(primary.pauses, 1);
    expect(session.requestedPlaying, false);
    await session.playFromUser();
    final second = requests.last.arguments as int;
    expect(second, isNot(first));
    await interrupt(first, 'noisy');
    expect(primary.state.playing, true);
    await interrupt(second, 'noisy');
    expect(primary.state.playing, false);
    await session.play();
    expect(primary.plays, 1);
    expect(notices, [
      MobileVideoAudioPause.focusLost,
      MobileVideoAudioPause.outputDisconnected,
    ]);
  });

  test('manual pause wins a pending OS focus request', () async {
    final pending = Completer<bool>();
    grant = () => pending.future;
    final opening = session.open(file);
    await Future<void>.delayed(Duration.zero);
    await session.pauseFromUser();
    pending.complete(true);
    await opening;
    expect(primary.opens, [false]);
    expect(notices, isEmpty);
    expect(requests.map((call) => call.method), ['acquire', 'release']);
  });

  test('Media3-compatible alternate does not request this focus', () async {
    final alternate = _Engine();
    session.attachAlternate(alternate);
    await session.open(file);
    expect(alternate.opens, [true]);
    expect(requests, isEmpty);
  });

  test('pause and resume acquire a new lease without reclaiming old focus',
      () async {
    await session.open(file);
    await session.pauseFromUser();
    await session.play();
    expect(primary.plays, 0);
    await session.playOrPause();
    expect(primary.plays, 1);
    expect(
        requests.map((call) => call.method), ['acquire', 'release', 'acquire']);
  });
}

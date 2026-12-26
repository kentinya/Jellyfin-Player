import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_engine.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_session.dart';
import 'package:media_kit/media_kit.dart';

class _Engine extends PlatformPlayer {
  _Engine() : super(configuration: const PlayerConfiguration());

  final calls = <Object>[];
  int disposed = 0;
  Completer<void>? closeGate;
  Completer<void>? openGate;
  int pauses = 0;

  void position(Duration position) {
    state = state.copyWith(position: position);
    positionController.add(position);
  }

  void failure(String message) => errorController.add(message);

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    calls.add((playable, play));
    await openGate?.future;
    state = state.copyWith(playing: play);
  }

  @override
  Future<void> pause() async {
    pauses++;
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> seek(Duration duration) async => calls.add(duration);

  @override
  Future<void> dispose() async {
    disposed++;
    await closeGate?.future;
    await super.dispose();
  }
}

class _MpvEngine extends Fake implements NativePlayer {
  final _engine = _Engine();
  List<Object> get calls => _engine.calls;

  @override
  Future<int> get handle async => 1;

  @override
  PlayerStream get stream => _engine.stream;

  @override
  Future<void> setProperty(String key, String value,
      {bool waitForInitialization = true}) async {
    calls.add((key, value));
  }

  @override
  Future<void> open(Playable playable,
          {bool play = true, bool synchronized = true}) =>
      _engine.open(playable, play: play);

  @override
  Future<void> dispose({bool synchronized = true}) => _engine.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/unified_dolby');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const start = Duration(seconds: 92);
  const target = Duration(seconds: 101);
  final url = Uri.parse('https://example.test/original.mkv');
  const headers = {'Authorization': 'test-token'};

  test('mpv enables automatic output dithering before opening video', () async {
    final primary = _MpvEngine();
    final session = MobilePlaybackSession(Player(platformPlayer: primary));
    addTearDown(session.dispose);

    await session.openSource(
        url: url, headers: headers, start: start, play: false);

    expect(primary.calls.take(2), [
      ('options/dither-depth', 'auto'),
      ('options/dither', 'fruit'),
    ]);
    expect(primary.calls, hasLength(3));
    expect((primary.calls.last as (Media, bool)).$1.uri, url.toString());
  });

  test('one UI subscription observes both engines and the same commands',
      () async {
    final primary = _Engine();
    final session = MobilePlaybackSession(Player(platformPlayer: primary));
    final ui = Player(platformPlayer: session);
    final calls = <MethodCall>[];
    final positions = <Duration>[];
    final errors = <String>[];
    final pos = ui.stream.position.listen(positions.add);
    final err = ui.stream.error.listen(errors.add);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    try {
      final alternate = MobileDolbyEngine(channel);
      session.attachAlternate(alternate);
      await session.openSource(
          url: url,
          headers: headers,
          start: start,
          play: true,
          dolbyProfile: 5);
      expect(calls.single.arguments, {
        'uri': url.toString(),
        'headers': headers,
        'start': 92000,
        'play': true,
        'dvProfile': 5,
      });
      Future<void> event(String name, Object data) =>
          messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec()
                .encodeMethodCall(MethodCall(name, data)),
            (_) {},
          );
      primary.position(const Duration(seconds: 8));
      primary.failure('inactive primary');
      await event('state', {
        'dolby': true,
        'audioReady': true,
        'position': start.inMilliseconds,
        'duration': 600000,
        'audio': [
          {'id': '1:0', 'codec': 'truehd', 'selected': true},
        ],
        'text': [
          {'id': '2:0', 'language': 'zh', 'selected': true},
        ],
      });
      expect(await alternate.waitForStartup(), DolbyStartup.ready);
      expect(ui.state.track.audio.codec, 'truehd');
      expect(ui.state.track.subtitle.language, 'zh');
      await ui.seek(target);
      await ui.pause();
      await ui.play();
      await ui.playOrPause();
      await ui.setRate(1.25);
      await ui.setAudioTrack(ui.state.track.audio);
      await ui.setSubtitleTrack(SubtitleTrack.no());
      expect(calls.map((x) => x.method).skip(1),
          ['seek', 'pause', 'play', 'play', 'speed', 'audio', 'subtitle']);
      await Future<void>.delayed(Duration.zero);
      expect(positions, isNot(contains(const Duration(seconds: 8))));
      expect(errors, isEmpty);
      await session.usePrimary();
      primary.position(target);
      await ui.seek(start);
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.method, 'shutdown');
      expect(primary.calls, [start]);
      expect(ui.state.position, target);
      expect(positions, containsAllInOrder([start, target]));
      expect(errors, isEmpty);
    } finally {
      await pos.cancel();
      await err.cancel();
      await ui.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
    expect(primary.disposed, 1);
  });

  test('fallback forwards no old events and waits until the alternate closes',
      () async {
    final primary = _Engine();
    final alternate = _Engine()..closeGate = Completer<void>();
    final session = MobilePlaybackSession(Player(platformPlayer: primary));
    final observed = <String>[];
    final sub = session.stream.error.listen(observed.add);
    session.attachAlternate(alternate);
    alternate.failure('queued stale error');
    var closed = false;
    final fallback = session.usePrimary().then((_) => closed = true);
    primary.failure('current error');
    await Future<void>.delayed(Duration.zero);
    expect(observed, ['current error']);
    expect(closed, isFalse);
    expect(session.usingAlternate, isFalse);
    final open = session.openSource(
        url: url, headers: headers, start: start, play: false);
    await Future<void>.delayed(Duration.zero);
    expect(primary.calls, isEmpty);
    alternate.closeGate!.complete();
    await Future.wait([fallback, open]);
    final args = primary.calls.single as (Media, bool);
    expect(args.$1.uri, url.toString());
    expect(args.$1.start, start);
    expect(args.$1.httpHeaders, headers);
    expect(args.$2, isFalse);
    await session.openSource(
        url: url, headers: headers, start: Duration.zero, play: true);
    final fromBeginning = primary.calls.last as (Media, bool);
    expect(fromBeginning.$1.start, isNull);
    expect(fromBeginning.$2, isTrue);
    await sub.cancel();
    await session.dispose();
    await session.dispose();
    expect(alternate.disposed, 1);
    expect(primary.disposed, 1);
  });

  test('background pause wins even when an older open resolves later',
      () async {
    final primary = _Engine()..openGate = Completer<void>();
    final session = MobilePlaybackSession(Player(platformPlayer: primary));
    final open = session.openSource(
        url: url, headers: headers, start: start, play: true);
    expect(session.requestedPlaying, isTrue);
    await session.pause();
    expect(session.requestedPlaying, isFalse);
    primary.openGate!.complete();
    await open;
    expect(primary.state.playing, isFalse);
    expect(primary.pauses, 2);
    await session.dispose();
  });

  test('closing during Media3 startup releases both engines exactly once',
      () async {
    final primary = _Engine();
    final alternate = _Engine();
    final session = MobilePlaybackSession(Player(platformPlayer: primary));
    session.attachAlternate(alternate);
    await Future.wait([session.dispose(), session.dispose()]);
    await session.seek(target);
    expect(primary.disposed, 1);
    expect(alternate.disposed, 1);
    expect(alternate.calls, isEmpty);
  });
}

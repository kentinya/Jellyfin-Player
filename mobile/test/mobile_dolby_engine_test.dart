import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_engine.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/dolby_transport');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MobileDolbyEngine engine;
  late List<MethodCall> calls;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    engine = MobileDolbyEngine(channel);
  });
  tearDown(() async {
    await engine.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });
  Future<void> event(String name, Object data) async {
    await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(name, data)),
        (_) {});
  }

  test('normal playback carries position and never unmutes unverified Dolby',
      () async {
    await engine.open(Media(
      'https://example.test/one',
      start: const Duration(seconds: 92),
      httpHeaders: {'Authorization': 'demo'},
      extras: {'dvProfile': 5},
    ));
    final open = calls.single;
    expect(open.method, 'open');
    expect(open.arguments['start'], 92000);
    expect(open.arguments['dvProfile'], 5);
    await event('state',
        {'playing': true, 'width': 3840, 'height': 2160, 'dolby': false});
    expect(engine.dolbyDecoderConfirmed, isFalse);
    expect(calls.map((item) => item.method), isNot(contains('unmute')));
    await event('state', {
      'playing': true,
      'position': 93000,
      'duration': 920000,
      'width': 3840,
      'height': 2160,
      'dolby': true,
      'audioReady': true,
    });
    expect(await engine.waitForStartup(), DolbyStartup.ready);
    expect(engine.state.position, const Duration(seconds: 93));
    expect(engine.state.videoParams.w, 3840);
    await engine.unmute();
    expect(calls.last.method, 'unmute');
  });

  test('network failure is separate from selecting an incompatible decoder',
      () async {
    await event('failure', 'network');
    expect(await engine.waitForStartup(), DolbyStartup.network);
    expect(engine.dolbyDecoderConfirmed, isFalse);
  });

  test('verified video must still wait for audio selection and readiness',
      () async {
    final startup = engine.waitForStartup();
    var settled = false;
    startup.then((_) => settled = true);
    await event('state', {'dolby': true, 'audioReady': false});
    expect(engine.dolbyDecoderConfirmed, isTrue);
    expect(settled, isFalse);
    await event('state', {'dolby': true, 'audioReady': true});
    expect(await startup, DolbyStartup.ready);
  });

  test('no playable audio is not reported as successful Dolby playback',
      () async {
    await event('state', {'dolby': true, 'audioReady': false});
    await event('failure', 'audio');
    expect(await engine.waitForStartup(), DolbyStartup.audioUnsupported);
  });

  test('runtime audio errors ask for a different track without a network error',
      () async {
    await event('state', {'dolby': true, 'audioReady': true});
    expect(await engine.waitForStartup(), DolbyStartup.ready);
    final error = engine.stream.error.first;
    await event('failure', 'audio');
    expect(await error, mobileDolbyAudioError);
  });

  test('supported embedded tracks are usable through the existing controls',
      () async {
    await event('state', {
      'dolby': true,
      'audio': [
        {'id': '1:0', 'language': 'en', 'selected': true, 'codec': 'mp4a-latm'},
        {
          'id': '1:1',
          'language': 'jpn',
          'selected': false,
          'codec': 'truehd',
          'channels': 8,
          'sampleRate': 48000,
          'bitrate': 3360000,
        },
      ],
      'text': [
        {'id': '2:0', 'language': 'zh', 'selected': true},
      ],
    });
    expect(engine.state.track.audio.id, '1:0');
    expect(engine.state.track.subtitle.id, '2:0');
    final trueHd = engine.state.tracks.audio.last;
    expect(trueHd.codec, 'truehd');
    expect(trueHd.channelscount, 8);
    expect(trueHd.samplerate, 48000);
    expect(trueHd.bitrate, 3360000);
    await engine.setAudioTrack(trueHd);
    await engine.setSubtitleTrack(SubtitleTrack.no());
    await engine.seek(const Duration(minutes: 2));
    expect(calls.map((item) => item.method), ['audio', 'subtitle', 'seek']);
    expect(calls.first.arguments['track'], '1:1');
    expect(calls.last.arguments['position'], 120000);
  });
}

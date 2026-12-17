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
      'dolby': true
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

  test('supported embedded tracks are usable through the existing controls',
      () async {
    await event('state', {
      'dolby': true,
      'audio': [
        {'id': '1:0', 'language': 'en', 'selected': true, 'codec': 'mp4a-latm'},
        {'id': '1:1', 'language': 'jpn', 'selected': false},
      ],
      'text': [
        {'id': '2:0', 'language': 'zh', 'selected': true},
      ],
    });
    expect(engine.state.track.audio.id, '1:0');
    expect(engine.state.track.subtitle.id, '2:0');
    await engine.setAudioTrack(engine.state.tracks.audio.last);
    await engine.setSubtitleTrack(SubtitleTrack.no());
    await engine.seek(const Duration(minutes: 2));
    expect(calls.map((item) => item.method), ['audio', 'subtitle', 'seek']);
    expect(calls.first.arguments['track'], '1:1');
    expect(calls.last.arguments['position'], 120000);
  });
}

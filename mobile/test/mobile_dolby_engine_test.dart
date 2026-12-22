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

  test('startup distinguishes a missing video frame from other timeouts',
      () async {
    Future<DolbyStartup> startup() => engine.waitForStartup(
          timeout: Duration.zero,
          inputTimeout: Duration.zero,
          reportFirstFrameTimeout: true,
        );
    expect(await startup(), DolbyStartup.noVideoFormat);
    await event(
        'state', {'videoCodec': 'video/hevc', 'renderedFirstFrame': false});
    expect(await startup(), DolbyStartup.firstFrameTimeout);
    await event(
        'state', {'videoCodec': 'video/hevc', 'renderedFirstFrame': true});
    expect(await startup(), DolbyStartup.unsupported);
  });

  test(
      'an unsubmitted PQ frame and missing HDR10+ metadata are distinguishable',
      () async {
    Future<DolbyStartup> startup() => engine.waitForStartup(
          timeout: Duration.zero,
          inputTimeout: Duration.zero,
          reportFirstFrameTimeout: true,
        );
    await engine.dispose();
    engine = MobileDolbyEngine(channel, sdrToHdr: true, strictSurface: true);
    await engine.open(Media('https://example.test/pq.mkv'));
    await event(
        'state', {'renderedFirstFrame': true, 'pqSurfaceSubmitted': false});
    expect(await startup(), DolbyStartup.notPresented);

    await engine.dispose();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(Media('https://example.test/hdr10plus.mkv',
        extras: {'hdr10PlusCodec': 'hevc'}));
    await event('state', {'renderedFirstFrame': true, 'hdr10Plus': false});
    expect(await startup(), DolbyStartup.outputUnavailable);
    await event('state', {'surfaceAvailable': false});
    expect(await startup(), DolbyStartup.surfaceUnavailable);
  });

  test('Media3 gives input, first frame and output separate time budgets',
      () async {
    const step = Duration(milliseconds: 300);
    DolbyStartup? result;
    final startup = engine
        .waitForStartup(
          inputTimeout: const Duration(milliseconds: 500),
          timeout: const Duration(milliseconds: 500),
          reportFirstFrameTimeout: true,
        )
        .then((value) => result = value);

    await Future<void>.delayed(step);
    await event('state', {'bufferedMs': 200});
    await Future<void>.delayed(step);
    await event('state', {'videoCodec': 'video/hevc'});
    await Future<void>.delayed(step);
    expect(result, isNull);

    await event('state', {'renderedFirstFrame': true});
    await Future<void>.delayed(step);
    expect(result, isNull);
    await event('state', {'dolby': true, 'audioReady': true});
    expect(await startup, DolbyStartup.ready);
  });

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

  test('strict Android surface accepts a real SDR frame without native Dolby',
      () async {
    await engine.dispose();
    calls.clear();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(Media('https://example.test/original.mkv'));
    expect(calls.single.arguments['strictSurface'], true);
    expect(calls.single.arguments['sdrToHdr'], isNull);
    var ready = false;
    final startup = engine.waitForStartup().then((value) {
      ready = true;
      return value;
    });
    await event('state', {'dolby': true, 'audioReady': true});
    expect(ready, false);
    await event('state', {
      'surfaceReady': true,
      'audioReady': true,
      'videoCodec': 'video/avc',
      'outputTransfer': 'sdr',
    });
    expect(await startup, DolbyStartup.ready);
    expect(engine.outputTransfer, 'sdr');
  });

  test('native Dolby startup requires real Dolby, not just a base picture',
      () async {
    await engine.dispose();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine
        .open(Media('https://example.test/av1.mkv', extras: {'dvProfile': 10}));
    var ready = false;
    final startup = engine.waitForStartup().then((value) {
      ready = true;
      return value;
    });
    await event('state', {
      'surfaceReady': true,
      'audioReady': true,
      'dolby': false,
    });
    expect(ready, isFalse);
    await event('state', {
      'surfaceReady': true,
      'audioReady': true,
      'dolby': true,
    });
    expect(await startup, DolbyStartup.ready);
  });

  test('strict silent playback can accept a proven picture at EOF', () async {
    await engine.dispose();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(Media('https://example.test/one-frame.mp4'));
    var ready = false;
    final startup = engine.waitForStartup().then((value) {
      ready = true;
      return value;
    });
    await event('state', {
      'completed': true,
      'surfaceReady': false,
      'audioReady': true,
    });
    expect(ready, isFalse);
    await event('state', {
      'completed': true,
      'surfaceReady': true,
      'audioReady': true,
    });
    expect(await startup, DolbyStartup.ready);
  });

  test('Dolby compatible base uses ordinary audio readiness', () async {
    await engine.dispose();
    calls.clear();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(
        Media('https://example.test/base.mkv', extras: {'hdr10Base': true}));
    expect(calls.single.arguments['hdr10Base'], true);
    final startup = engine.waitForStartup();
    await event('state', {
      'hdr10Base': true,
      'surfaceReady': true,
      'audioReady': true,
      'audio': [
        {'id': '1', 'codec': 'audio/true-hd', 'selected': true},
      ],
      'outputTransfer': 'pq',
    });
    expect(await startup, DolbyStartup.ready);
    expect(engine.dolbyDecoderConfirmed, isFalse);
  });

  test('explicit SDR conversion stops on missing HDR output', () async {
    await engine.dispose();
    calls.clear();
    engine = MobileDolbyEngine(channel, strictSurface: true, sdrToHdr: true);
    await engine.open(Media('https://example.test/original.mkv'));
    expect(calls.single.arguments['sdrToHdr'], true);
    await event('failure', 'hdrProcessing');
    expect(
        await engine.waitForStartup(), DolbyStartup.hdrProcessingUnavailable);
    expect(calls.map((item) => item.method), isNot(contains('unmute')));
  });

  test('HDR10 base waits for both the video frame and audio readiness',
      () async {
    await engine.open(Media('https://example.test/original.mkv',
        extras: {'hdr10Base': true}));
    expect(calls.single.arguments['hdr10Base'], true);
    expect(calls.single.arguments['dvProfile'], isNull);
    var settled = false;
    final result = engine.waitForStartup().then((value) {
      settled = true;
      return value;
    });
    await event('state', {'dolby': true, 'audioReady': true});
    expect(settled, false);
    await event('state', {'hdr10Base': true, 'audioReady': false});
    expect(settled, false);
    await event('state', {
      'hdr10Base': true,
      'audioReady': true,
      'audioOutput': 'pcm',
      'outputTransfer': 'pq',
      'width': 3840,
      'height': 2160,
      'position': 250,
    });
    expect(await result, DolbyStartup.ready);
    expect(engine.hdr10BaseConfirmed, true);
    expect(engine.dolbyDecoderConfirmed, false);
    expect(engine.audioOutputMode, 'PCM');
    expect(engine.outputTransfer, 'pq');
  });

  test('HDR10+ base waits for dynamic metadata from the decoder', () async {
    await engine.dispose();
    calls.clear();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(Media('https://example.test/original.mkv',
        extras: {'hdr10PlusCodec': 'av1'}));
    expect(calls.single.arguments['hdr10PlusCodec'], 'av1');
    expect(calls.single.arguments['dvProfile'], isNull);
    var settled = false;
    final result = engine.waitForStartup().then((value) {
      settled = true;
      return value;
    });
    await event('state', {
      'surfaceReady': true,
      'audioReady': true,
      'outputTransfer': 'pq',
    });
    expect(settled, isFalse);
    await event('state', {
      'surfaceReady': true,
      'audioReady': true,
      'hdr10Plus': true,
    });
    expect(await result, DolbyStartup.ready);
    expect(engine.hdr10PlusConfirmed, isTrue);
  });

  test('Video diagnostics are forwarded for the selected original', () async {
    await engine.open(
        Media('https://example.test/vc1.mkv', extras: {'diagnoseVideo': true}));
    expect(calls.single.arguments['diagnoseVideo'], isTrue);
    calls.clear();
    await engine.open(Media('https://example.test/other.mkv'));
    expect(calls.single.arguments.containsKey('diagnoseVideo'), isFalse);
  });

  test('strict SurfaceView for TrueHD waits for HEVC base and PCM', () async {
    await engine.dispose();
    calls.clear();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(Media('https://example.test/original.mkv',
        extras: {'hdr10Base': true}));
    expect(calls.single.arguments['strictSurface'], true);
    expect(calls.single.arguments['hdr10Base'], true);
    var settled = false;
    final result = engine.waitForStartup().then((value) {
      settled = true;
      return value;
    });
    await event('state', {'surfaceReady': true, 'audioReady': true});
    expect(settled, false);
    await event('state', {
      'surfaceReady': true,
      'hdr10Base': true,
      'audioReady': false,
    });
    expect(settled, false);
    await event('state', {
      'surfaceReady': true,
      'hdr10Base': true,
      'audioReady': true,
      'audioOutput': 'pcm',
    });
    expect(await result, DolbyStartup.ready);
    expect(engine.audioOutputMode, 'PCM');
  });

  test('network failure is separate from selecting an incompatible decoder',
      () async {
    await event('failure', 'network');
    expect(await engine.waitForStartup(), DolbyStartup.network);
    expect(engine.dolbyDecoderConfirmed, isFalse);
  });

  test('Media3 parser failure maps to the shared container failure', () async {
    await engine.dispose();
    calls.clear();
    engine = MobileDolbyEngine(channel, strictSurface: true);
    await engine.open(Media('https://example.test/original.ogv'));
    await event('failure', 'mediaFormat');
    expect(await engine.waitForStartup(), DolbyStartup.mediaFormat);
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

  test('one native recovery keeps resume, buffering, and EOF separate',
      () async {
    await event('state', {
      'dolby': true,
      'audioReady': true,
      'playing': true,
      'position': 92000,
      'duration': 600000,
    });
    expect(await engine.waitForStartup(), DolbyStartup.ready);
    await event('state', {
      'recovering': true,
      'recoveryPosition': 92000,
      'position': 0,
      'completed': true,
      'duration': 0,
    });
    expect(engine.state.position, const Duration(seconds: 92));
    expect(engine.state.duration, const Duration(minutes: 10));
    expect(engine.state.buffering, isTrue);
    expect(engine.state.completed, isFalse);
    await engine.setForeground(false);
    await engine.pause();
    expect(calls.map((item) => item.method), ['foreground', 'pause']);
    final failure = engine.stream.error.first;
    await event('failure', 'network');
    expect(await failure, 'network connection failed');
    await event('state', {'position': 0, 'duration': 0});
    expect(engine.state.position, const Duration(seconds: 92));
    expect(engine.recovering, isFalse);
  });

  test('server rejection is not a decoder fallback trigger', () async {
    await event('failure', 'source');
    expect(await engine.waitForStartup(), DolbyStartup.sourceRejected);
    expect(engine.terminalFailure, DolbyStartup.sourceRejected);
  });

  test(
      'HDMI is opt-in and audio output evidence never comes from the source codec',
      () async {
    await engine.dispose();
    engine = MobileDolbyEngine(channel, hdmiAudio: true);
    await engine
        .open(Media('https://example.test/one', extras: {'dvProfile': 8}));
    expect(calls.last.arguments['hdmiAudio'], isTrue);
    await event('state', {
      'audio': [
        {'id': '1:0', 'codec': 'truehd', 'selected': true},
      ],
      'audioOutput': 'pcm',
    });
    expect(engine.state.track.audio.codec, 'truehd');
    expect(engine.audioOutputMode, 'PCM');
    await event('state', {'audioOutput': 'bitstream'});
    expect(engine.audioOutputMode, '原码（播放器侧）');
    await event('state', {});
    expect(engine.audioOutputMode, isNull);
  });

  test('post-startup failure is visible before route activation', () async {
    await event('state', {'dolby': true, 'audioReady': true});
    expect(await engine.waitForStartup(), DolbyStartup.ready);
    await event('failure', 'decoder');
    expect(engine.terminalFailure, DolbyStartup.unsupported);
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

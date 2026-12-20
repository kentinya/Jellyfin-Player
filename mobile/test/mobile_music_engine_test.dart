import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:jellyfin_cinema_mobile/mobile_lan_http.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_engine.dart';
import 'package:media_kit/media_kit.dart';

class _StreamPlayer extends PlatformPlayer {
  _StreamPlayer() : super(configuration: const PlayerConfiguration());
}

class _NativeEngine extends Fake implements NativePlayer {
  final _streamPlayer = _StreamPlayer();
  final calls = <String>[];
  final properties = <String, String>{};
  Media? added;
  bool acceptsMedia = true;

  @override
  List<Media> current = [];

  @override
  PlayerStream get stream => _streamPlayer.stream;

  @override
  Future<void> dispose({bool synchronized = true}) => _streamPlayer.dispose();

  @override
  Future<String> getProperty(String property,
          {bool waitForInitialization = true}) async =>
      property == 'playlist-count'
          ? (acceptsMedia && added != null ? '1' : '0')
          : properties[property] ?? '';

  @override
  Future<void> setProperty(String property, String value,
      {bool waitForInitialization = true}) async {
    properties[property] = value;
    if (property == 'playlist-pos') calls.add('select:$value');
  }

  @override
  Future<void> stop(
      {bool open = false, bool notify = true, bool synchronized = true}) async {
    calls.add('stop');
  }

  @override
  Future<void> pause({bool synchronized = true}) async => calls.add('pause');

  @override
  Future<void> play({bool synchronized = true}) async => calls.add('play');

  @override
  Future<void> add(Media media, {bool synchronized = true}) async {
    calls.add('add');
    added = media;
  }

  @override
  Future<void> open(Playable playable,
          {bool play = true, bool synchronized = true}) async =>
      calls.add('open:$play');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final song = Uri.parse('http://192.168.1.2/Audio/song/stream');
  final relay = Uri.parse('http://127.0.0.1:9000/media/${'a' * 48}.mp3');

  test('Android music configures shorter OpenSL ES batches before opening',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final native = _NativeEngine();
    final music = NativeMobileMusicEngine(
      createPlayer: () => Player(platformPlayer: native),
    );
    addTearDown(music.dispose);
    await music.prepare();
    expect(native.properties['options/opensles-frames-per-enqueue'], '1024');
    expect(native.calls, isEmpty);
  });

  for (final background in [false, true]) {
    test('protected music opens one URL with background=$background', () async {
      final native = _NativeEngine();
      final music = NativeMobileMusicEngine(
        createPlayer: () => Player(platformPlayer: native),
        resolve: (_) => MobileLanMedia(relay, {}, relay: true),
      );
      addTearDown(music.dispose);
      await music.prepare();
      if (background) await music.pauseForBackground();
      native.calls.clear();
      const resume = Duration(seconds: 8);
      await music.open(song,
          headers: {'Authorization': 'upstream-only'}, start: resume);

      expect(native.calls, [
        'stop',
        'pause',
        'add',
        'select:0',
        if (background) 'pause' else 'play'
      ]);
      expect(native.properties['options/access-references'], 'no');
      expect(native.properties['options/autoload-files'], 'no');
      expect(native.added?.uri, relay.toString());
      expect(native.added?.start, resume);
      expect(native.added?.httpHeaders, isEmpty);
    });
  }

  test('music reports rejected protected media before selecting it', () async {
    final native = _NativeEngine()..acceptsMedia = false;
    final music = NativeMobileMusicEngine(
      createPlayer: () => Player(platformPlayer: native),
      resolve: (_) => MobileLanMedia(relay, {}, relay: true),
    );
    addTearDown(music.dispose);
    await music.prepare();
    await expectLater(music.open(song, headers: {}), throwsStateError);
    expect(native.calls, ['stop', 'pause', 'add']);
    expect(music.networkStream, isFalse);
  });

  test('HTTPS music uses the normal MediaKit open', () async {
    final native = _NativeEngine();
    final music = NativeMobileMusicEngine(
      createPlayer: () => Player(platformPlayer: native),
    );
    addTearDown(music.dispose);
    await music.prepare();
    await music.open(Uri.parse('https://media.example/song.mp3'), headers: {});
    expect(native.calls, ['open:true']);
  });
}

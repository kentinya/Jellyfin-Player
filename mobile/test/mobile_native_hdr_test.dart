import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_native_hdr.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

const _video = MediaTrackInfo(
  type: 'Video',
  codec: 'hevc',
  profile: 'Main 10',
  bitDepth: 10,
  videoRangeType: 'HDR10',
  width: 3840,
  height: 2160,
  frameRate: 23.976,
);
const _channel = MethodChannel('test/native_hdr');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'only admitted plain HDR10 originals with known text subtitles use native',
      () {
    expect(
      canTryNativeHdr(
        delivery: VideoDelivery.directPlay,
        tracks: [_video, const MediaTrackInfo(type: 'Subtitle', codec: 'ass')],
      ),
      isTrue,
    );
    for (final codec in [null, 'hdmv_pgs_subtitle', 'dvd_subtitle']) {
      expect(
        canTryNativeHdr(
          delivery: VideoDelivery.directPlay,
          tracks: [_video, MediaTrackInfo(type: 'Subtitle', codec: codec)],
        ),
        isFalse,
      );
    }
    expect(
      canTryNativeHdr(delivery: VideoDelivery.remux, tracks: [_video]),
      isFalse,
    );
    expect(
      canTryNativeHdr(delivery: VideoDelivery.directPlay, tracks: const [
        MediaTrackInfo(type: 'Video', codec: 'h264', videoRangeType: 'SDR'),
      ]),
      isFalse,
    );
  });

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, String> properties;
  late List<String> operations;
  late bool active, decoded, ignoreWidReset, lost;
  late Object? surface;

  setUp(() {
    operations = [];
    active = decoded = true;
    ignoreWidReset = lost = false;
    surface = {'window': 19, 'width': 1920, 'height': 1080};
    properties = {
      'current-vo': 'mediacodec_embed',
      'hwdec-current': 'mediacodec'
    };
    messenger.setMockMethodCallHandler(_channel, (call) async {
      operations.add(call.method);
      if (call.method == 'acquire') return surface;
      if (call.method == 'valid') return true;
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    _channel.setMethodCallHandler(null);
  });

  MobileNativeHdrSession session({bool dolby5ToSdr = false}) =>
      MobileNativeHdrSession(
        bridge: _channel,
        dolby5ToSdr: dolby5ToSdr,
        read: (key) async {
          operations.add('read:$key');
          if (key == 'video-out-params/dolby-vision-profile') {
            throw StateError('mpv has no frame-level DV profile property');
          }
          return properties[key.replaceFirst('options/', '')] ?? '';
        },
        write: (key, value) async {
          operations.add('$key=$value');
          if (key == 'wid' && value == '0' && ignoreWidReset) return;
          properties[key] = value;
        },
        stop: () async {
          operations.add('stop');
        },
        current: () => active,
        decodedFrame: () => decoded,
        onLost: () => lost = true,
        acquireLimit: const Duration(milliseconds: 12),
        verifyLimit: const Duration(milliseconds: 12),
        poll: const Duration(milliseconds: 1),
      );

  test(
      'mount native display, verify live decoder and safely release before fallback',
      () async {
    final hdr = session();
    expect(
        await hdr.start(() async {
          operations.add('open-original');
          expect(properties['mute'], 'yes');
          expect(properties['vo'], 'mediacodec_embed');
          expect(properties['wid'], '19');
        }),
        isTrue);
    expect(properties['mute'], 'no');
    expect(await hdr.detach(), isTrue);
    expect(
        operations,
        containsAllInOrder([
          'acquire',
          'vo=null',
          'android-surface-size=1920x1080',
          'wid=19',
          'hwdec=mediacodec',
          'vo=mediacodec_embed',
          'valid',
          'mute=yes',
          'open-original',
          'mute=no',
          'stop',
          'vo=null',
          'wid=0',
          'release',
        ]));
    expect(await hdr.detach(), isTrue);
    expect(operations.where((item) => item == 'release'), hasLength(1));
  });

  test('P5 starts with GPU output and Dolby data, without optional probes',
      () async {
    properties.addAll({
      'current-vo': 'gpu-next',
      'hwdec-current': '',
      'video-out-params/colormatrix': 'dolbyvision',
    });
    final p5 = session(dolby5ToSdr: true);
    decoded = false; // even before the independent Media Kit event
    expect(
        await p5.start(() async {
          operations.add('open-paused');
        }, runMutedPreroll: () async {
          operations.add('run-muted');
          expect(properties['mute'], 'yes');
          properties['video-out-params/w'] = '3840';
        }),
        isTrue);
    expect(
        operations,
        containsAllInOrder([
          'open-paused',
          'run-muted',
          'read:video-out-params/w',
          'mute=no',
        ]));
    for (final probe in [
      'hwdec-current',
      'current-tracks/video/dolby-vision-profile',
      'video-target-params/gamma',
      'video-target-params/primaries',
    ]) {
      expect(operations, isNot(contains('read:$probe')));
    }
    expect(await p5.detach(), isTrue);
  });

  for (final matrix in ['', 'bt.2020-ncl']) {
    test('P5 GPU output without Dolby frame data stays covered ($matrix)',
        () async {
      properties.addAll({
        'current-vo': 'gpu-next',
        'video-out-params/w': '3840',
        'video-out-params/colormatrix': matrix,
        'current-tracks/video/dolby-vision-profile': '5',
      });
      final p5 = session(dolby5ToSdr: true);
      expect(await p5.start(() async {}), isFalse);
      expect(p5.dolby5Failure, MobileDolby5Failure.metadata);
      expect(properties['mute'], 'yes');
      expect(await p5.detach(), isTrue);
    });
  }

  test('a decoded P5 frame without GPU output cannot unmute', () async {
    properties.addAll({
      'current-vo': 'gpu-next',
      'hwdec-current': 'mediacodec-copy',
      'video-dec-params/w': '3840',
    });
    final p5 = session(dolby5ToSdr: true);
    expect(await p5.start(() async {}), isFalse);
    expect(p5.dolby5Failure, MobileDolby5Failure.presentation);
    expect(properties['mute'], 'yes');
    expect(await p5.detach(), isTrue);
  });

  test('P5 does not start on a renderer other than its configured GPU path',
      () async {
    properties.addAll({
      'current-vo': 'mediacodec_embed',
      'hwdec-current': 'mediacodec-copy',
      'current-tracks/video/dolby-vision-profile': '5',
      'video-out-params/w': '3840',
      'video-out-params/colormatrix': 'bt.2020-ncl',
      'video-target-params/gamma': 'srgb',
      'video-target-params/primaries': 'bt.709',
    });
    final p5 = session(dolby5ToSdr: true);
    expect(await p5.start(() async {}), isFalse);
    expect(p5.dolby5Failure, MobileDolby5Failure.renderer);
    expect(properties['mute'], 'yes');
    expect(await p5.detach(), isTrue);
  });

  test('redimensions a live native HDR surface without opening or releasing it',
      () async {
    final hdr = session();
    expect(
        await hdr.start(() async {
          operations.add('open-original');
        }),
        isTrue);
    expect(await hdr.hasLiveSurface(), isTrue);
    Future<void> size(int width, int height) async {
      await messenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
            MethodCall('surfaceSize', {'width': width, 'height': height})),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
    }

    await size(0, 100);
    await size(384, 216);
    await size(384, 216);
    await size(1920, 1080);
    expect(operations.where((item) => item == 'android-surface-size=384x216'),
        hasLength(1));
    expect(operations.where((item) => item == 'android-surface-size=1920x1080'),
        hasLength(2));
    expect(operations.where((item) => item == 'open-original'), hasLength(1));
    expect(operations, isNot(contains('stop')));
    expect(operations, isNot(contains('release')));
    expect(lost, isFalse);
    expect(await hdr.detach(), isTrue);
    expect(await hdr.hasLiveSurface(), isFalse);
  });

  test('a texture decoder or missing frame cannot claim native startup',
      () async {
    final hdr = session();
    properties['current-vo'] = 'gpu';
    decoded = false;
    expect(await hdr.start(() async {}), isFalse);
    expect(properties['mute'], 'yes');
    expect(await hdr.detach(), isTrue);
    expect(properties['mute'], 'no');
  });

  test('unmounted route cannot start playback or acquire a surface', () async {
    final hdr = session();
    active = false;
    expect(await hdr.start(() async => fail('cannot open')), isFalse);
    expect(operations, isEmpty);
    expect(await hdr.detach(), isTrue);
  });

  test('invalid platform surface never reaches mpv', () async {
    final hdr = session();
    surface = {'window': 0, 'width': 1920, 'height': 1080};
    expect(await hdr.start(() async => fail('cannot open')), isFalse);
    expect(operations, ['acquire']);
  });

  test('surface loss reaches the route and never frees an attached JNI ref',
      () async {
    final hdr = session();
    expect(await hdr.start(() async {}), isTrue);
    await messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec()
          .encodeMethodCall(const MethodCall('surfaceLost')),
      (_) {},
    );
    expect(lost, isTrue);
    ignoreWidReset = true;
    expect(await hdr.detach(), isFalse);
    expect(operations, isNot(contains('release')));
  });
}

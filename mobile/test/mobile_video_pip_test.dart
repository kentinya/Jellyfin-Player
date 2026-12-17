import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_pip.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/video_pip');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MobileVideoPip pip;
  late List<String> events;
  late int owner;
  late FutureOr<bool> Function() accept;

  Future<void> mode(String method,
      [Map<String, Object> args = const {}]) async {
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, {'owner': owner, ...args}),
      ),
      (_) {},
    );
  }

  setUp(() {
    events = [];
    accept = () => true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      if (call.method == 'enter') {
        owner = call.arguments['owner'] as int;
        return await accept();
      }
      return null;
    });
    pip = MobileVideoPip(
      channel: channel,
      onBackground: () => events.add('background'),
      onVisible: () => events.add('visible'),
      onCommand: (play) => events.add(play ? 'play' : 'pause'),
    );
  });

  tearDown(() {
    pip.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<bool> enter() => pip.enter(
        aspect: 16 / 9,
        playing: true,
        prepare: () async {},
        current: () => true,
      );

  test('ordinary background pauses and cannot start PiP', () async {
    expect(await pip.supported(), isTrue);
    pip.lifecycle(AppLifecycleState.hidden);
    expect(pip.compact.value, isFalse);
    expect(await enter(), isFalse);
    expect(events, isNot(contains('visible')));
    expect(events.first, 'background');
  });

  test('system rejects PiP without leaving compact UI or changing playback',
      () async {
    accept = () => false;
    expect(await enter(), isFalse);
    expect(pip.compact.value, isFalse);
    expect(pip.blocksAutoplay, isFalse);
    expect(events, isEmpty);
  });

  test('small window retains playback, expansion is not dismissal', () async {
    expect(await enter(), isTrue);
    expect(pip.compact.value, isTrue);
    pip.lifecycle(AppLifecycleState.hidden);
    expect(events, isEmpty);
    await mode('mode', {'active': true});
    await mode('pause', {'owner': owner + 1});
    await mode('pause');
    await mode('play');
    await mode('mode', {'active': false});
    pip.lifecycle(AppLifecycleState.resumed);
    expect(pip.compact.value, isFalse);
    expect(events, ['visible', 'pause', 'play', 'visible']);
  });

  test('dismissal pauses whether stop comes before or after mode exit',
      () async {
    for (final stopFirst in [true, false]) {
      pip.lifecycle(AppLifecycleState.resumed);
      expect(await enter(), isTrue);
      await mode('mode', {'active': true});
      events.clear();
      if (stopFirst) await mode('stopped');
      await mode('mode', {'active': false});
      if (!stopFirst) await mode('stopped');
      await mode('play');
      expect(events, ['background']);
      expect(pip.compact.value, isFalse);
    }
  });

  test('a stop while pinned pauses and prevents remote playback until visible',
      () async {
    expect(await enter(), isTrue);
    await mode('mode', {'active': true});
    events.clear();
    await mode('stopped');
    await mode('play');
    expect(events, ['background']);
    await mode('started');
    await mode('play');
    expect(events, ['background', 'visible', 'play']);
  });
}

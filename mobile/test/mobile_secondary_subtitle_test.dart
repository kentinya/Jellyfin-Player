import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_secondary_subtitle.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_chrome.dart';
import 'package:jellyfin_universal_player/video_secondary_subtitle.dart';
import 'package:media_kit/media_kit.dart';

const _main = SubtitleTrack('1', '主字幕', 'zh', codec: 'subrip');
const _second = SubtitleTrack('2', '英语', 'en', codec: 'ass');
const _bitmap = SubtitleTrack('3', '位图', null, codec: 'hdmv_pgs_subtitle');

class _Fixture {
  final values = <String, String>{
    'sid': '1',
    'secondary-sid': 'no',
    MobileSecondarySubtitle.cueProperty: '',
  };
  final writes = <(String, String)>[];
  Future<void> Function(String)? onCue;
  bool current = true;
  bool ignoreWrites = false;
  final positions = StreamController<Duration>.broadcast(sync: true);
  late final controller = MobileSecondarySubtitle(
    current: () => current,
    positions: positions.stream,
    available: () => [_main, _second, _bitmap],
    read: (key) async => values[key] ?? '',
    write: (key, value) async {
      writes.add((key, value));
      if (!ignoreWrites && key == VideoSecondarySubtitle.localProperty) {
        values['secondary-sid'] = value;
      }
    },
    observe: (key, listener) async {
      expect(key, MobileSecondarySubtitle.cueProperty);
      onCue = listener;
    },
  );
}

class _Engine extends PlatformPlayer {
  _Engine() : super(configuration: const PlayerConfiguration()) {
    state = const PlayerState(
      playing: true,
      position: Duration(seconds: 25),
      duration: Duration(minutes: 28),
      videoParams: VideoParams(dw: 1920, dh: 1080),
      subtitle: ['First line', 'Second line'],
    );
  }
}

void main() {
  test(
      'chooses a different internal text track, follows the native cue and clears on primary change',
      () async {
    final f = _Fixture();
    final c = f.controller;
    addTearDown(f.positions.close);
    addTearDown(c.dispose);
    final options = await c.options();
    expect(options!.tracks, [_second]);
    expect(options.activeId, 'no');
    expect(await c.select('1'), isFalse);
    expect(await c.select('3'), isFalse);
    expect(f.writes, isEmpty);
    f.values[MobileSecondarySubtitle.cueProperty] = 'First line';
    expect(await c.select('2'), isTrue);
    expect(c.text.value, 'First line');
    expect(f.values['sid'], '1');
    expect(f.writes, [(VideoSecondarySubtitle.localProperty, '2')]);
    await f.onCue!('Next line');
    expect(c.text.value, 'Next line');
    await f.onCue!('');
    expect(c.text.value, isEmpty);
    await f.onCue!('Last line');
    await c.resetBeforePrimaryChange();
    expect(c.text.value, isEmpty);
    expect(f.values['secondary-sid'], 'no');
    await f.onCue!('obsolete subtitle');
    expect(c.text.value, isEmpty);
  });

  test('failed verification is not rendered, idle native cue cannot enable it',
      () async {
    final f = _Fixture()..ignoreWrites = true;
    final c = f.controller;
    addTearDown(f.positions.close);
    addTearDown(c.dispose);
    expect(await c.select('2'), isFalse);
    await f.onCue!('must not render');
    expect(c.text.value, isEmpty);
    expect(f.values['sid'], '1');
    f.values['sid'] = 'no';
    expect(await c.options(), isNull);
  });

  testWidgets('clears a subtitle gap even if the native observer skips null',
      (t) async {
    final f = _Fixture();
    final c = f.controller;
    addTearDown(f.positions.close);
    addTearDown(c.dispose);
    f.values[MobileSecondarySubtitle.cueProperty] = 'Before seek';
    expect(await c.select('2'), isTrue);
    expect(c.text.value, 'Before seek');
    // No observation callback during an empty time range.
    f.values[MobileSecondarySubtitle.cueProperty] = '';
    f.positions.add(const Duration(seconds: 9));
    await t.pump(const Duration(milliseconds: 110));
    expect(c.text.value, isEmpty);
  });

  testWidgets('secondary caption remains visible with transport hidden',
      (t) async {
    final e = _Engine();
    final p = Player(platformPlayer: e);
    final cue = ValueNotifier('Second line');
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(800, 420);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MobileVideoChrome(
        player: p,
        title: 'Film',
        ready: true,
        fullscreen: true,
        back: () {},
        toggleFullscreen: () {},
        tools: const [],
        activeSegment: () => null,
        secondaryText: cue,
      )),
    ));
    final line = find.byKey(const ValueKey('mobile-secondary-cue'));
    expect(line, findsOneWidget);
    final caption = t.widget<Text>(line);
    expect(caption.style?.backgroundColor, isNull);
    expect(caption.style?.shadows, isNotEmpty);
    expect(find.text('First line'), findsOneWidget);
    final primary = t.widget<Text>(
      find.byKey(const ValueKey('mobile-primary-cue')),
    );
    expect(primary.style?.backgroundColor, isNull);
    expect(primary.style?.shadows, isNotEmpty);
    expect(t.getCenter(line).dy, lessThan(150));
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(milliseconds: 220));
    expect(find.byTooltip('退出全屏').hitTestable(), findsNothing);
    expect(line, findsOneWidget);
    cue.value = '';
    await t.pump();
    expect(line, findsNothing);
    expect(find.text('First line'), findsOneWidget);
    expect(find.text('Second line'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    cue.dispose();
    await e.dispose();
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_dolby_engine.dart';
import 'package:jellyfin_cinema_mobile/mobile_media3_subtitles.dart';
import 'package:jellyfin_cinema_mobile/mobile_subtitle_selection.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/media3_captions');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const srt = '1\n00:00:01,000 --> 00:00:02,000\n中文\n';
  final zh = ExternalSubtitle(
      label: '中文', uri: Uri.parse('https://jelly.example/item/0/Stream.SRT'));
  final en = ExternalSubtitle(
      label: 'English',
      uri: Uri.parse('https://jelly.example/item/1/Stream.vtt'));
  late MobileDolbyEngine engine;
  late MobileMedia3Subtitles dual;
  late MobileSubtitleSelection primary;
  late List<MethodCall> calls;
  late bool active;
  late Future<String> Function(ExternalSubtitle) download;
  late bool applyOK;
  setUp(() {
    calls = [];
    active = true;
    applyOK = true;
    download = (_) async => srt;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'externalSubtitle' ? applyOK : null;
    });
    engine = MobileDolbyEngine(channel);
    dual = MobileMedia3Subtitles(
      engine: engine,
      current: () => active,
      available: () => [zh, en],
      primaryExternal: () => primary.external,
      download: (item) => download(item),
    );
    primary = MobileSubtitleSelection(
        apply: engine.setSubtitleTrack,
        isCurrent: () => active,
        applyExternal: dual.applyPrimary);
  });
  tearDown(() async {
    await engine.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
      'primary and second external tracks deliver only bytes without reopening',
      () async {
    await primary.useServer(zh, download);
    expect(primary.external, zh);
    expect((await dual.options())!.external, [en]);
    expect(await dual.selectExternal(zh), isFalse);
    expect(await dual.selectExternal(en), isTrue);
    expect((await dual.options())!.activeExternal, en);
    expect(calls.map((call) => call.method),
        ['externalSubtitle', 'externalSubtitle']);
    expect(calls[0].arguments.keys,
        unorderedEquals(['format', 'secondary', 'data']));
    expect(calls[0].arguments['format'], 'srt');
    expect(calls[0].arguments['secondary'], false);
    expect(utf8.decode(calls[0].arguments['data'] as Uint8List), srt);
    expect(calls[1].arguments['format'], 'vtt');
    expect(calls[1].arguments['secondary'], true);
  });

  test('local file selection can replace one lane or be cancelled', () async {
    const picker = MethodChannel('app.jellyfincinema/subtitle_picker');
    var cancelled = false;
    messenger.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'pick');
      if (cancelled) return null;
      return {
        'name': 'captions.srt',
        'format': 'srt',
        'data': Uint8List.fromList(utf8.encode(srt)),
      };
    });
    try {
      await primary.useServer(zh, download);
      await primary.useLocal(() => dual.pickLocal(secondary: false));
      expect(primary.external, isNull);
      expect(dual.primaryLocal, 'captions.srt');
      expect(calls.last.arguments['secondary'], false);
      expect(await dual.selectLocal(), isTrue);
      expect((await dual.options())!.activeLocal, 'captions.srt');
      expect(calls.last.arguments['secondary'], true);
      cancelled = true;
      final count = calls.length;
      expect(await dual.selectLocal(), isFalse);
      expect((await dual.options())!.activeLocal, 'captions.srt');
      expect(calls.length, count);
    } finally {
      messenger.setMockMethodCallHandler(picker, null);
    }
  });

  test('embedded second choices exclude primary and bitmap tracks', () async {
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('state', {
        'secondaryTextId': 't2',
        'text': [
          {
            'id': 't1',
            'codec': 'subrip',
            'selected': true,
            'secondaryText': true
          },
          {'id': 't2', 'codec': 'ssa', 'secondaryText': true},
          {'id': 't3', 'codec': 'pgs', 'secondaryText': false},
        ]
      })),
      (_) {},
    );
    expect(engine.state.track.subtitle.id, 't1');
    expect((await dual.options())!.activeId, 't2');
    expect((await dual.options())!.tracks.map((t) => t.id), ['t2']);
    expect(await dual.select('t1'), isFalse);
    expect(await dual.select('t3'), isFalse);
    expect(await dual.select('t2'), isTrue);
    expect(calls.single.method, 'secondarySubtitle');
    expect(calls.single.arguments['track'], 't2');
  });

  test('an old download cannot turn second subtitles back on', () async {
    final pending = Completer<String>();
    download = (_) => pending.future;
    final switchTo = dual.selectExternal(zh);
    await dual.select('no');
    pending.complete(srt);
    expect(await switchTo, isFalse);
    expect(calls.single.method, 'secondarySubtitle');
    expect(calls.single.arguments['track'], 'no');
  });

  test('invalid or stale subtitle does not replace the active selection',
      () async {
    await primary.useServer(zh, download);
    expect(primary.external, zh);
    applyOK = false;
    await primary.useServer(en, download);
    expect(primary.external, zh);
    active = false;
    expect(await dual.options(), isNull);
  });
}

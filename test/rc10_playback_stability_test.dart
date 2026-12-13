import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/playback_reporter.dart';
import 'package:jellyfin_universal_player/video_decode_recovery.dart';
import 'package:jellyfin_universal_player/video_playback_reporting.dart';
import 'package:jellyfin_universal_player/video_playback_session.dart';

const one = JellyfinItem(id: 'one', name: 'One', type: 'Episode');
const two = JellyfinItem(id: 'two', name: 'Two', type: 'Episode');
const three = JellyfinItem(id: 'three', name: 'Three', type: 'Episode');
const pos = Duration(seconds: 19);

PlaybackPlan makePlan(JellyfinItem item) => PlaybackPlan(
      item: item,
      mediaSourceId: '${item.id}-source',
      playSessionId: '${item.id}-session',
      supportsDirectPlay: true,
      directUrl: Uri.parse('https://example.test/stream/${item.id}'),
    );

VideoPlaybackReporting makeReporting(
  Future<http.Response> Function(http.Request) handler, {
  void Function(bool)? status,
  bool Function()? canSend,
}) {
  final api = JellyfinApi(client: MockClient(handler))
    ..setServer('https://example.test/jf');
  addTearDown(api.dispose);
  return VideoPlaybackReporting(PlaybackReporter(api),
      onSyncStatus: status ?? (_) {}, canSend: canSend ?? () => true);
}

Future<void> tick() => Future<void>.delayed(Duration.zero);
String event(http.Request request) =>
    '${request.url.path.split('/').last}:${(jsonDecode(request.body) as Map)['ItemId']}';

void main() {
  test(
      'a decoder failure only affects the current selection, even before reopening',
      () {
    final first = VideoDecodeRecovery();
    final other = VideoDecodeRecovery();
    const preferHardware = true;
    expect(first.trySoftware(preferHardware), isTrue);
    expect(first.hwdec(preferHardware), 'no');
    expect(first.trySoftware(preferHardware), isFalse);
    expect(other.hwdec(preferHardware), 'auto-safe');
    first.reset();
    expect(first.hwdec(preferHardware), 'auto-safe');
    expect(first.trySoftware(false), isFalse);
    expect(first.hwdec(false), 'no');
    expect(first.hwdec(preferHardware), 'auto-safe');
  });

  test('slow start cannot block opening another episode; stop stays ordered',
      () async {
    final calls = <String>[];
    final states = <bool>[];
    final bodies = <Map<String, dynamic>>[];
    final hold = Completer<http.Response>();
    final reporting = makeReporting((request) async {
      calls.add(event(request));
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      if (calls.length == 1) return hold.future;
      return http.Response('', 204);
    }, status: states.add);
    final a = makePlan(one), b = makePlan(two);
    final opened = <String>[];
    final session = VideoPlaybackSession(
      initialItem: one,
      refresh: (item) async => item,
      negotiate: (item) async => [item == one ? a : b],
      readPosition: () => pos,
    );
    Future<void> open({Duration? resumeOverride}) async {
      final attempt = session.beginOpen(
          forceTranscode: false, resumeOverride: resumeOverride)!;
      opened.add(attempt.plan.item.id);
      session.markOpened();
      reporting.begin(attempt.plan,
          position: attempt.resume, paused: false, playMethod: 'DirectPlay');
    }

    await session.start(configure: () async {}, open: open);
    await tick();
    expect(calls, ['Playing:one']);
    await session.switchItem(() async => two, prepareEngine: () async {},
        stopPrevious: (plan, position) async {
      unawaited(reporting.end(plan, position: position));
    }, didSelect: () {}, open: open);
    expect(opened, ['one', 'two']);
    expect(calls, ['Playing:one']);
    hold.complete(http.Response('', 204));
    await tick();
    expect(calls, ['Playing:one', 'Stopped:one', 'Playing:two']);
    expect(bodies[1]['PositionTicks'], 190000000);
    expect(states, [false], reason: 'the old start cannot update the new page');
    await reporting.end(b, position: pos);
  });

  test('rapid replacement drops updates for a selection that never reported',
      () async {
    final calls = <String>[];
    final hold = Completer<http.Response>();
    final reporting = makeReporting((request) async {
      calls.add(event(request));
      if (calls.length == 1) return hold.future;
      return http.Response('', 204);
    });
    final a = makePlan(one), b = makePlan(two), c = makePlan(three);
    void begin(PlaybackPlan plan) => reporting.begin(plan,
        position: pos, paused: false, playMethod: 'DirectPlay');
    begin(a);
    await tick();
    begin(b);
    begin(c);
    hold.complete(http.Response('', 204));
    await tick();
    expect(calls, ['Playing:one', 'Stopped:one', 'Playing:three']);
    await reporting.end(c, position: pos);
  });

  test('sync errors retry on heartbeat without piling up background requests',
      () async {
    final calls = <String>[];
    final states = <bool>[];
    final hold = Completer<http.Response>();
    final reporting = makeReporting((request) async {
      calls.add(event(request));
      if (calls.length == 1) return http.Response('', 503);
      if (calls.length == 2) return hold.future;
      return http.Response('', 204);
    }, status: states.add);
    final a = makePlan(one);
    reporting.begin(a, position: pos, paused: false, playMethod: 'DirectPlay');
    await tick();
    expect(states, [true]);
    for (var i = 0; i < 5; i++) {
      reporting.progress(position: pos, paused: i.isEven);
    }
    await tick();
    expect(calls, ['Playing:one', 'Playing:one']);
    hold.complete(http.Response('', 204));
    await tick();
    expect(calls, ['Playing:one', 'Playing:one', 'Progress:one']);
    expect(states, [true, false]);
    await reporting.end(a, position: pos);
  });

  test('an immediate exit still reports final progress', () async {
    final calls = <String>[];
    final reporting = makeReporting((request) async {
      calls.add(event(request));
      expect((jsonDecode(request.body) as Map)['PositionTicks'], 190000000);
      return http.Response('', 204);
    });
    final a = makePlan(one);
    reporting.begin(a,
        position: Duration.zero, paused: false, playMethod: 'DirectPlay');
    await reporting.end(a, position: pos, saveOnExit: true);
    expect(calls, ['Stopped:one']);
  });

  test('old events are not sent after the Jellyfin account changes', () async {
    var stillSignedIn = true;
    final calls = <String>[];
    final hold = Completer<http.Response>();
    final reporting = makeReporting((request) async {
      calls.add(event(request));
      return hold.future;
    }, canSend: () => stillSignedIn);
    final a = makePlan(one), b = makePlan(two);
    reporting.begin(a, position: pos, paused: false, playMethod: 'DirectPlay');
    await tick();
    reporting.begin(b, position: pos, paused: false, playMethod: 'DirectPlay');
    stillSignedIn = false;
    hold.complete(http.Response('', 204));
    await reporting.end(b, position: pos);
    expect(calls, ['Playing:one']);
  });
}

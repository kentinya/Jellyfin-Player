import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/audio_session.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/music_playback_session.dart';
import 'package:jellyfin_universal_player/queue_controller.dart';

const a = JellyfinItem(id: 'a', name: 'A', type: 'Audio');
const b = JellyfinItem(id: 'b', name: 'B', type: 'Audio');
const c = JellyfinItem(id: 'c', name: 'C', type: 'Audio');

class FakeEngine implements MusicPlaybackEngine {
  final originalTracks = <List<MediaTrackInfo>>[];
  final opens = <({Uri uri, Duration? start})>[];
  Future<void> Function(Uri)? onOpen;
  int stops = 0;
  @override
  Duration position = Duration.zero;
  @override
  bool playing = false;
  @override
  Future<void> prepare() async {}
  @override
  Future<void> open(Uri uri,
      {required Map<String, String> headers, Duration? start}) async {
    opens.add((uri: uri, start: start));
    expect(headers.keys, contains('Authorization'));
    await onOpen?.call(uri);
    position = start ?? Duration.zero;
    playing = true;
  }

  @override
  Future<void> stop() async {
    stops++;
    playing = false;
  }
}

class ManualHeartbeat implements Timer {
  Future<void> Function()? callback;
  @override
  bool isActive = false;
  @override
  int tick = 0;
  Timer schedule(Future<void> Function() callback) {
    this.callback = callback;
    isActive = true;
    return this;
  }

  Future<void> pulse() async {
    if (!isActive) return;
    tick++;
    await callback!();
  }

  @override
  void cancel() {
    isActive = false;
  }
}

class Harness {
  Harness(
      {this.host = 'example.test',
      this.transcodeFirst = false,
      this.fallback = false,
      this.resumeSeconds = 30,
      ManualHeartbeat? heartbeat}) {
    api = JellyfinApi(client: MockClient(_handle), deviceId: 'music-test');
    api.restoreSession(
        serverUrl: 'https://$host/jf',
        savedToken: 'token',
        savedUserId: 'u',
        savedUsername: 'test');
    session = heartbeat == null
        ? MusicPlaybackSession(
            engine: engine,
            configureDecoder: (tracks) async =>
                engine.originalTracks.add(tracks),
            onChange: () {})
        : MusicPlaybackSession(
            engine: engine,
            onChange: () {},
            scheduleHeartbeat: heartbeat.schedule);
    addTearDown(api.dispose);
    addTearDown(session.dispose);
  }

  final String host;
  final bool transcodeFirst, fallback;
  final int resumeSeconds;
  final engine = FakeEngine();
  late final JellyfinApi api;
  late final MusicPlaybackSession session;
  final reports = <({String event, Map<String, dynamic> data})>[];
  final negotiations = <({String id, String? ticks})>[];
  Future<void> Function(String id)? onNegotiate;
  int Function(String event)? reportStatus;
  Future<void> Function(String event)? onReport;

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.pathSegments;
    if (path.contains('Sessions')) {
      final event = path.last;
      reports.add((
        event: event,
        data: jsonDecode(request.body) as Map<String, dynamic>
      ));
      await onReport?.call(event);
      return http.Response('', reportStatus?.call(event) ?? 204);
    }
    if (path.last == 'PlaybackInfo') {
      final id = path[path.length - 2];
      negotiations
          .add((id: id, ticks: request.url.queryParameters['StartTimeTicks']));
      await onNegotiate?.call(id);
      return http.Response(
          jsonEncode({
            'PlaySessionId': '$host-$id',
            'MediaSources': [
              {
                'Id': id,
                'SupportsDirectPlay': !transcodeFirst,
                'MediaStreams': [
                  {'Type': 'Audio', 'Codec': id == 'a' ? 'opus' : 'flac'}
                ],
                if (transcodeFirst || fallback)
                  'TranscodingUrl': '/Audio/$id/transcode.mp3',
              }
            ],
          }),
          200);
    }
    return http.Response(
        jsonEncode({
          'Id': path.last,
          'Name': path.last,
          'Type': 'Audio',
          'RunTimeTicks': 3600000000,
          'UserData': {'PlaybackPositionTicks': resumeSeconds * 10000000},
        }),
        200);
  }

  Iterable<String> get opens => engine.opens.map((x) => x.uri.pathSegments[2]);
}

void main() {
  for (final codec in ['opus', ' OpUs ', 'flac', 'mp3', 'aac', null, '']) {
    test('Windows decoder preference for codec $codec', () {
      expect(
        shouldPreferLibopus(isWindows: true, tracks: [
          MediaTrackInfo(type: 'Audio', codec: codec),
        ]),
        codec == 'opus' || codec == ' OpUs ',
      );
    });
  }

  test('other platforms and ambiguous sources keep automatic selection', () {
    const opus = MediaTrackInfo(type: 'Audio', codec: 'opus');
    const flac = MediaTrackInfo(type: 'Audio', codec: 'flac');
    expect(shouldPreferLibopus(isWindows: false, tracks: [opus]), isFalse);
    expect(shouldPreferLibopus(isWindows: true, tracks: []), isFalse);
    expect(shouldPreferLibopus(isWindows: true, tracks: [opus, flac]), isFalse);
    expect(shouldPreferLibopus(isWindows: true, tracks: [opus, opus]), isTrue);
  });

  test('each music open uses the new source metadata', () async {
    final h = Harness();
    await h.session.start(h.api, a, [a, b]);
    await h.session.next();
    expect(h.engine.originalTracks.map((tracks) => tracks.single.codec),
        ['opus', 'flac']);
  });

  test('opening and changing tracks does not hold the UI for Playing reports',
      () async {
    final h = Harness();
    await h.session.start(h.api, a, [a, b]);
    final arrival = Completer<void>();
    final report = Completer<void>();
    addTearDown(() {
      if (!report.isCompleted) report.complete();
    });
    h.onReport = (event) async {
      if (event == 'Playing') {
        arrival.complete();
        await report.future;
      }
    };
    final switching = h.session.next();
    await arrival.future.timeout(const Duration(seconds: 1));
    expect(h.session.current, b);
    expect(h.session.loading, isFalse);
    report.complete();
    await switching.timeout(const Duration(seconds: 1));
  });

  test('starts an album, resumes, and uses the existing app-wide queue',
      () async {
    final h = Harness();
    final nonAudio = JellyfinItem(id: 'other', name: 'Other', type: 'Movie');
    await h.session.start(h.api, a, [a, nonAudio, b]);
    expect(h.session.queue, [a, b]);
    expect(h.session.position, const Duration(seconds: 30));
    expect(h.engine.opens.single.start, const Duration(seconds: 30));
    h.engine.position = const Duration(seconds: 41);
    await h.session.next();
    expect(h.session.current, b);
    expect(h.session.controller?.index, 1);
    expect(h.reports.where((x) => x.event == 'Stopped').single.data,
        containsPair('PositionTicks', 410000000));
    await h.session.previous();
    expect(h.opens, ['a', 'b', 'a']);
  });

  test('rapid selection discards an older track lookup', () async {
    final h = Harness();
    final entered = Completer<void>(), release = Completer<void>();
    h.onNegotiate = (id) async {
      if (id == 'b') {
        entered.complete();
        await release.future;
      }
    };
    await h.session.start(h.api, a, [a, b, c]);
    final older = h.session.next();
    await entered.future;
    await h.session.next();
    release.complete();
    await older;
    expect(h.opens, ['a', 'c']);
    expect(h.session.current, c);
  });

  test('stop fences an in-flight native open; a new start still works',
      () async {
    final h = Harness();
    final entered = Completer<void>(), release = Completer<void>();
    h.engine.onOpen = (uri) async {
      if (uri.path.contains('/a/')) {
        entered.complete();
        await release.future;
      }
    };
    final old = h.session.start(h.api, a, [a, b]);
    await entered.future;
    final stopped = h.session.stop();
    final newer = h.session.start(h.api, b, [a, b]);
    release.complete();
    await Future.wait([old, stopped, newer]);
    expect(h.opens, ['a', 'b']);
    expect(h.engine.stops, 1);
    expect(h.session.current, b);
    expect(
        h.reports
            .where((x) => x.event == 'Playing')
            .map((x) => x.data['ItemId']),
        ['b']);
  });

  test('if a newer lookup fails, an already-opened track remains reportable',
      () async {
    final h = Harness();
    final entered = Completer<void>(), release = Completer<void>();
    h.engine.onOpen = (uri) async {
      entered.complete();
      await release.future;
    };
    h.onNegotiate = (id) async {
      if (id == 'b') throw StateError('offline');
    };
    final first = h.session.start(h.api, a, [a, b]);
    await entered.future;
    await h.session.next();
    expect(h.session.error, isNotNull);
    release.complete();
    await first;
    expect(h.session.current, a);
    expect(h.reports.single.data['ItemId'], 'a');
  });

  test('transcode-first restores absolute progress without a second seek',
      () async {
    final h = Harness(transcodeFirst: true);
    await h.session.start(h.api, a, [a]);
    expect(h.engine.originalTracks.single, isEmpty);
    expect(h.engine.opens.single.start, isNull);
    expect(h.engine.opens.single.uri.path, endsWith('/a/transcode.mp3'));
    expect(h.reports.first.data, containsPair('PlayMethod', 'Transcode'));
    h.engine.position = const Duration(seconds: 12);
    expect(h.session.position, const Duration(seconds: 42));
    await h.session.stop();
    expect(h.reports.last.data, containsPair('PositionTicks', 420000000));
  });

  test(
      'direct-open failure tries a single server transcode with no double seek',
      () async {
    final h = Harness(fallback: true);
    h.engine.onOpen = (url) async {
      if (url.path.endsWith('/stream')) throw StateError('decoder');
    };
    await h.session.start(h.api, a, [a]);
    expect(h.engine.opens.map((o) => o.start),
        [const Duration(seconds: 30), null]);
    expect(h.engine.originalTracks.first.single.codec, 'opus');
    expect(h.engine.originalTracks.last, isEmpty);
    expect(h.reports.single.data['PlayMethod'], 'Transcode');
    expect(h.session.position, const Duration(seconds: 30));
  });

  test('shuffle with repeat off ends after each track plays', () async {
    final h = Harness();
    await h.session.start(h.api, a, [a, b]);
    h.session.toggleShuffle();
    await h.session.next(completed: true);
    await h.session.next(completed: true);
    expect(h.opens, ['a', 'b']);
    expect(h.session.controller?.canGoNext, isFalse);
  });

  test('auto repeat-one restarts at zero rather than using saved progress',
      () async {
    final h = Harness();
    await h.session.start(h.api, a, [a, b]);
    h.session.cycleRepeat();
    h.session.cycleRepeat();
    expect(h.session.controller?.repeat, RepeatMode.one);
    await h.session.next(completed: true);
    expect(h.negotiations.map((r) => r.ticks), ['300000000', '0']);
    expect(h.opens, ['a', 'a']);
    expect(h.engine.opens.last.start, isNull);
  });

  test('switching servers stops the previous stream on its original server',
      () async {
    final old = Harness(host: 'old.test'), next = Harness(host: 'new.test');
    await old.session.start(old.api, a, [a]);
    await old.session.start(next.api, b, [b]);
    expect(old.reports.map((x) => x.event), ['Playing', 'Stopped']);
    expect(next.reports.single.data['PlaySessionId'], 'new.test-b');
    expect(old.reports.last.data['PlaySessionId'], 'old.test-a');
    await old.session.stop();
  });

  test(
      'progress heartbeat retries transient start failure without blocking playback',
      () async {
    final heartbeat = ManualHeartbeat();
    final h = Harness(heartbeat: heartbeat);
    var starts = 0;
    h.reportStatus = (event) => event == 'Playing' && ++starts == 1 ? 503 : 204;
    await h.session.start(h.api, a, [a]);
    expect(h.session.loading, false);
    expect(h.engine.playing, true);
    expect(starts, 1);
    h.engine.position = const Duration(seconds: 53);
    await heartbeat.pulse();
    expect(starts, 2);
    expect(h.reports.map((r) => r.event), ['Playing', 'Playing', 'Progress']);
    expect(h.reports.last.data['PositionTicks'], 530000000);
    await h.session.stop();
    await heartbeat.pulse();
    expect(h.reports.last.event, 'Stopped');
    expect(h.reports.length, 4);
  });
}

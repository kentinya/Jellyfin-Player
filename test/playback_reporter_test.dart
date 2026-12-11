import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/playback_reporter.dart';

void main() {
  final plan = PlaybackPlan(
    item: const JellyfinItem(id: 'movie', name: 'Test', type: 'Movie'),
    mediaSourceId: 'source',
    playSessionId: 'session',
    supportsDirectStream: true,
    directUrl: Uri.parse('https://example.test/jf/Videos/movie/stream'),
  );

  JellyfinApi createApi(Future<http.Response> Function(http.Request) handler) {
    final api = JellyfinApi(deviceId: 'reporter', client: MockClient(handler));
    api.setServer('https://example.test/jf');
    addTearDown(api.dispose);
    return api;
  }

  test(
    'sends the session, method, pause state and exact supplied position',
    () async {
      final requests = <http.Request>[];
      final reporter = PlaybackReporter(
        createApi((request) async {
          requests.add(request);
          return http.Response('', 204);
        }),
      );
      await reporter.start(plan, position: const Duration(seconds: 7));
      await reporter.progress(
        plan,
        position: const Duration(milliseconds: 8500),
        paused: true,
        playMethod: 'Transcode',
      );
      await reporter.stop(plan, position: const Duration(seconds: 9));

      expect(requests.map((r) => r.url.path), [
        '/jf/Sessions/Playing',
        '/jf/Sessions/Playing/Progress',
        '/jf/Sessions/Playing/Stopped',
      ]);
      final bodies = requests.map((r) => jsonDecode(r.body) as Map).toList();
      for (final body in bodies) {
        expect(body['ItemId'], 'movie');
        expect(body['MediaSourceId'], 'source');
        expect(body['PlaySessionId'], 'session');
      }
      expect(bodies.map((b) => b['PositionTicks']), [
        70000000,
        85000000,
        90000000,
      ]);
      expect(bodies.first['PlayMethod'], 'DirectStream');
      expect(bodies[1]['PlayMethod'], 'Transcode');
      expect(bodies[1]['IsPaused'], true);
      expect(bodies.last, isNot(contains('PlayMethod')));
      expect(bodies.last['Failed'], false);
    },
  );

  test('start and progress expose errors; stop is best effort', () async {
    var attempts = 0;
    final reporter = PlaybackReporter(
      createApi((_) async {
        attempts++;
        return http.Response('', 503);
      }),
    );
    final failure = throwsA(isA<JellyfinApiException>());
    await expectLater(reporter.start(plan, position: Duration.zero), failure);
    await expectLater(
      reporter.progress(plan, position: Duration.zero, paused: false),
      failure,
    );
    await reporter.stop(plan, position: Duration.zero);
    expect(attempts, 3, reason: 'reporting POSTs are not retried here');
  });

  testWidgets('stop may return before a stalled server response', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final reporter = PlaybackReporter(createApi((_) => response.future));
    var finished = false;
    final stop = reporter
        .stop(
          plan,
          position: Duration.zero,
          deadline: const Duration(seconds: 3),
        )
        .then((_) => finished = true);
    await tester.pump(const Duration(seconds: 2));
    expect(finished, false);
    await tester.pump(const Duration(seconds: 1));
    expect(finished, true);
    response.complete(http.Response('', 204));
    await tester.pump();
    await stop;
  });

  testWidgets('heartbeat keeps the RC9 cadence and can be stopped', (
    tester,
  ) async {
    var ticks = 0;
    final timer = PlaybackReporter.heartbeat(() async {
      ticks++;
    });
    addTearDown(timer.cancel);
    await tester.pump(const Duration(seconds: 9));
    expect(ticks, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, 1);
    timer.cancel();
    await tester.pump(const Duration(seconds: 10));
    expect(ticks, 1);
  });
}

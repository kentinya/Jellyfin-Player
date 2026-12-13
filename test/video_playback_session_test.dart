import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_playback_session.dart';

JellyfinItem episode(String id, {int resumeSeconds = 0}) => JellyfinItem(
      id: id,
      name: id,
      type: 'Episode',
      playbackPositionTicks: resumeSeconds * 10000000,
      runTimeTicks: 36000000000,
    );

PlaybackPlan source(JellyfinItem item, String id, {bool transcode = false}) =>
    PlaybackPlan(
      item: item,
      mediaSourceId: id,
      playSessionId: '${item.id}-$id',
      directUrl: transcode ? null : Uri.parse('https://example.test/$id'),
      transcodeUrl:
          transcode ? Uri.parse('https://example.test/$id.m3u8') : null,
      supportsDirectPlay: !transcode,
    );

Future<void> nothing() async {}
Future<void> ignoreStop(PlaybackPlan _, Duration __) async {}

void main() {
  test('startup refreshes server resume and keeps it during buffering',
      () async {
    final original = episode('one');
    final latest = episode('one', resumeSeconds: 80);
    var position = Duration.zero;
    final calls = <String>[];
    final session = VideoPlaybackSession(
      initialItem: original,
      refresh: (item) async {
        expect(item, same(original));
        calls.add('refresh');
        return latest;
      },
      negotiate: (item) async {
        expect(item, same(latest));
        calls.add('negotiate');
        return [source(item, 'first')];
      },
      readPosition: () => position,
    );

    await session.start(
      configure: () async {
        calls.add('configure');
      },
      open: ({resumeOverride}) async {
        calls.add('open');
        final request = session.beginOpen(
            forceTranscode: false, resumeOverride: resumeOverride)!;
        expect(request.resume, const Duration(seconds: 80));
        expect(session.position(), const Duration(seconds: 80));
        session.markOpened();
      },
    );
    expect(calls, ['refresh', 'negotiate', 'configure', 'open']);
    position = const Duration(seconds: 81);
    expect(session.position(), position);
    position = Duration.zero;
    expect(session.position(), Duration.zero);
  });

  test('slow older episode response cannot replace a newer choice', () async {
    final slow = Completer<List<PlaybackPlan>>();
    final entered = Completer<void>();
    final item2 = episode('two');
    final item3 = episode('three', resumeSeconds: 34);
    final opened = <String>[];
    final session = VideoPlaybackSession(
      initialItem: episode('one'),
      refresh: (item) async => item,
      negotiate: (item) async {
        if (item == item2) {
          entered.complete();
          return slow.future;
        }
        return [source(item, item.id)];
      },
      readPosition: () => Duration.zero,
    );
    Future<void> change(JellyfinItem item) => session.switchItem(
          () async => item,
          prepareEngine: nothing,
          stopPrevious: ignoreStop,
          didSelect: () {},
          open: ({resumeOverride}) async {
            final attempt = session.beginOpen(
                forceTranscode: false, resumeOverride: resumeOverride)!;
            opened.add(attempt.plan.item.id);
            session.markOpened();
          },
        );
    final older = change(item2);
    await entered.future;
    await change(item3);
    slow.complete([source(item2, item2.id)]);
    await older;
    expect(session.item, same(item3));
    expect(opened, ['three']);
  });

  test('native opens are serialized even when the next choice is ready',
      () async {
    final firstOpen = Completer<void>();
    final releaseOpen = Completer<void>();
    final nextNegotiated = Completer<void>();
    final opened = <String>[];
    final session = VideoPlaybackSession(
      initialItem: episode('initial'),
      refresh: (item) async => item,
      negotiate: (item) async {
        if (item.id == 'second') nextNegotiated.complete();
        return [source(item, item.id)];
      },
      readPosition: () => Duration.zero,
    );
    Future<void> change(String id) => session.switchItem(
          () async => episode(id),
          prepareEngine: nothing,
          stopPrevious: ignoreStop,
          didSelect: () {},
          open: ({resumeOverride}) async {
            opened.add(session.item.id);
            if (session.item.id == 'first') {
              firstOpen.complete();
              await releaseOpen.future;
            }
          },
        );
    final first = change('first');
    await firstOpen.future;
    final second = change('second');
    await nextNegotiated.future;
    expect(opened, ['first']);
    releaseOpen.complete();
    await Future.wait([first, second]);
    expect(opened, ['first', 'second']);
  });

  test('auto picks direct play and keeps server order for equal paths',
      () async {
    final item = episode('one');
    final transcode = source(item, 'server-first', transcode: true);
    final mux = PlaybackPlan(
      item: item,
      mediaSourceId: 'remux',
      transcodeUrl: Uri.parse(
        'https://example.test/master.m3u8?VideoCodec=copy&AudioCodec=copy',
      ),
    );
    final firstDirect = source(item, 'direct-first');
    final lastDirect = source(item, 'direct-last');
    final offered = [transcode, mux, firstDirect, lastDirect];
    final session = VideoPlaybackSession(
      initialItem: item,
      refresh: (item) async => item,
      negotiate: (_) async => offered,
      readPosition: () => Duration.zero,
    );
    await session.start(
        configure: nothing,
        open: ({resumeOverride}) async {
          expect(session.plan, same(firstDirect));
          expect(session.sources, orderedEquals(offered));
        });
  });

  test(
      'without direct play, confirmed remux comes before audio or video encode',
      () async {
    final item = episode('one');
    PlaybackPlan path(String id, String query) => PlaybackPlan(
          item: item,
          mediaSourceId: id,
          transcodeUrl: Uri.parse('https://example.test/master.m3u8?$query'),
        );
    final video = path('video', 'AllowVideoStreamCopy=false');
    final audio = path('audio', 'VideoCodec=copy&AllowAudioStreamCopy=false');
    final mux = path('mux', 'VideoCodec=copy&AudioCodec=copy');
    var offers = [video, audio, mux];
    final session = VideoPlaybackSession(
      initialItem: item,
      refresh: (item) async => item,
      negotiate: (_) async => offers,
      readPosition: () => Duration.zero,
    );
    Future<void> open({Duration? resumeOverride}) async {}
    await session.start(configure: nothing, open: open);
    expect(session.plan, same(mux));
    offers = [video, audio];
    await session.start(configure: nothing, open: open);
    expect(session.plan, same(audio));
  });

  test(
      'manual source survives a same-item retry without affecting next episode',
      () async {
    final item = episode('one');
    var allowManual = true;
    Future<List<PlaybackPlan>> negotiate(JellyfinItem item) async => [
          source(item, 'direct'),
          if (allowManual) source(item, 'manual', transcode: true),
        ];
    final session = VideoPlaybackSession(
      initialItem: item,
      refresh: (item) async => item,
      negotiate: negotiate,
      readPosition: () => Duration.zero,
    );
    Future<void> open({Duration? resumeOverride}) async {}
    await session.start(configure: nothing, open: open);
    final manuallySelected = session.sources.last;
    await session.switchSource(manuallySelected,
        stopPrevious: ignoreStop, didSelect: () {}, open: open);
    await session.start(configure: nothing, open: open);
    expect(session.plan?.mediaSourceId, 'manual');
    expect(session.plan, isNot(same(manuallySelected)));
    allowManual = false;
    await expectLater(
        session.start(configure: nothing, open: open), throwsStateError);
    expect(session.plan?.mediaSourceId, 'manual');
    allowManual = true;
    await session.switchItem(() async => episode('two'),
        prepareEngine: nothing,
        stopPrevious: ignoreStop,
        didSelect: () {},
        open: open);
    expect(session.plan?.mediaSourceId, 'direct');
  });

  test('changing sources carries absolute progress across transcode offsets',
      () async {
    final current = episode('one', resumeSeconds: 30);
    final a = PlaybackPlan(
      item: current,
      mediaSourceId: 'transcoded',
      transcodeUrl: Uri.parse(
        'https://example.test/stream.mp4?startTimeTicks=10000000&MediaSourceId=transcoded',
      ),
    );
    final b = source(current, 'original');
    var enginePosition = Duration.zero;
    final session = VideoPlaybackSession(
      initialItem: current,
      refresh: (item) async => item,
      negotiate: (_) async => [a, b],
      readPosition: () => enginePosition,
    );
    await session.start(
        configure: nothing,
        open: ({resumeOverride}) async {
          final attempt = session.beginOpen(forceTranscode: false)!;
          expect(attempt.plan, same(b));
          enginePosition = attempt.resume;
          session.markOpened();
        });
    await session.switchSource(a, stopPrevious: ignoreStop, didSelect: () {},
        open: ({resumeOverride}) async {
      final attempt = session.beginOpen(
          forceTranscode: false, resumeOverride: resumeOverride)!;
      expect(attempt.engineStart, Duration.zero);
      expect(attempt.target.queryParameters, {
        'MediaSourceId': 'transcoded',
        'StartTimeTicks': '300000000',
      });
      session.markOpened();
    });
    enginePosition = const Duration(seconds: 12);
    await session.switchSource(
      b,
      stopPrevious: (plan, time) async {
        expect(plan, same(a));
        expect(time, const Duration(seconds: 42));
      },
      didSelect: () {},
      open: ({resumeOverride}) async {
        final attempt = session.beginOpen(
            forceTranscode: false, resumeOverride: resumeOverride)!;
        enginePosition = Duration.zero;
        expect(attempt.plan, same(b));
        expect(attempt.resume, const Duration(seconds: 42));
        expect(session.position(), const Duration(seconds: 42));
      },
    );
    expect(session.usingTranscode, false);
  });

  test('HLS fallback lands on the full timeline without adding an offset',
      () async {
    final item = episode('one', resumeSeconds: 30);
    final original = PlaybackPlan(
      item: item,
      mediaSourceId: 'one',
      directUrl: Uri.parse('https://example.test/original'),
      transcodeUrl: Uri.parse(
        'https://example.test/master.m3u8?startTimeTicks=300000000&PlaySessionId=s&tag=a&tag=b',
      ),
    );
    var enginePosition = const Duration(seconds: 175);
    final session = VideoPlaybackSession(
      initialItem: item,
      refresh: (item) async => item,
      negotiate: (_) async => [original],
      readPosition: () => enginePosition,
    );
    await session.start(
        configure: nothing,
        open: ({resumeOverride}) async {
          session.beginOpen(forceTranscode: false);
          session.markOpened();
        });
    final start = session.position();
    final fallback = session.beginOpen(
      forceTranscode: true,
      resumeOverride: start,
    )!;
    expect(fallback.engineStart, start);
    expect(fallback.target.queryParametersAll, {
      'PlaySessionId': ['s'],
      'tag': ['a', 'b'],
    });
    expect(session.offset, Duration.zero);
    enginePosition = Duration.zero;
    expect(session.position(), start);
    enginePosition = const Duration(seconds: 178);
    session.markOpened();
    expect(session.position(), const Duration(seconds: 178));
  });

  test('an HLS restart uses zero even while the engine has the old position',
      () async {
    final current = episode('one', resumeSeconds: 55);
    final hls = PlaybackPlan(
      item: current,
      mediaSourceId: 'one',
      transcodeProtocol: 'HLS',
      transcodeUrl:
          Uri.parse('https://example.test/route?STARTTIMETICKS=550000000'),
    );
    final session = VideoPlaybackSession(
      initialItem: current,
      refresh: (item) async => item,
      negotiate: (_) async => [hls],
      readPosition: () => const Duration(seconds: 102),
    );
    await session.switchItem(
      () async => current,
      restart: true,
      prepareEngine: nothing,
      stopPrevious: ignoreStop,
      didSelect: () {},
      open: ({resumeOverride}) async {
        final attempt = session.beginOpen(forceTranscode: false)!;
        expect(attempt.resume, Duration.zero);
        expect(attempt.engineStart, Duration.zero);
        expect(attempt.target.queryParameters, isEmpty);
        expect(session.position(), Duration.zero);
      },
    );
  });

  test('closing saves once and invalidates outstanding media discovery',
      () async {
    final options = Completer<List<PlaybackPlan>>();
    final entered = Completer<void>();
    final initial = episode('one');
    final session = VideoPlaybackSession(
      initialItem: initial,
      refresh: (item) async => item,
      negotiate: (_) {
        entered.complete();
        return options.future;
      },
      readPosition: () => Duration.zero,
    );
    final pending = session.start(
        configure: nothing,
        open: ({resumeOverride}) async => fail('opened after close'));
    await entered.future;
    var saves = 0;
    final closed = session.close(() async {
      saves++;
    });
    expect(session.close(() async => fail('duplicate close')), same(closed));
    options.complete([source(initial, 'old')]);
    await Future.wait([pending, closed]);
    expect(saves, 1);
    expect(session.closed, true);
    expect(session.plan, isNull);
    expect(session.beginOpen(forceTranscode: false), isNull);
  });

  test('stale negotiation errors are ignored without hiding current errors',
      () async {
    final entered = Completer<void>();
    final stale = Completer<List<PlaybackPlan>>();
    final session = VideoPlaybackSession(
      initialItem: episode('one'),
      refresh: (item) async => item,
      negotiate: (item) {
        if (item.id == 'old') {
          entered.complete();
          return stale.future;
        }
        return Future.error(StateError('current error'));
      },
      readPosition: () => Duration.zero,
    );
    Future<void> change(String id) =>
        session.switchItem(() async => episode(id),
            prepareEngine: nothing,
            stopPrevious: ignoreStop,
            didSelect: () {},
            open: ({resumeOverride}) async => fail('unexpected open'));
    final old = change('old');
    await entered.future;
    await expectLater(change('new'), throwsStateError);
    stale.completeError(StateError('old error'));
    await old;
    expect(session.item.id, 'one');
  });

  test('queued decoder recovery cannot reopen a superseded selection',
      () async {
    final entered = Completer<void>();
    final finish = Completer<void>();
    final newerReady = Completer<void>();
    final session = VideoPlaybackSession(
      initialItem: episode('initial'),
      refresh: (item) async => item,
      negotiate: (item) async {
        if (item.id == 'second') newerReady.complete();
        return [source(item, item.id)];
      },
      readPosition: () => Duration.zero,
    );

    Future<void> select(String id) => session.switchItem(
          () async => episode(id),
          prepareEngine: nothing,
          stopPrevious: ignoreStop,
          didSelect: () {},
          open: ({resumeOverride}) async {
            if (id == 'first') {
              entered.complete();
              await finish.future;
            }
          },
        );
    final first = select('first');
    await entered.future;
    final recovery = session.recover(() async => fail('reopened old item'));
    final second = select('second');
    await newerReady.future;
    finish.complete();
    await Future.wait([first, recovery, second]);
    expect(session.item.id, 'second');
  });

  test('a stale source choice cannot replace a newly selected episode',
      () async {
    final first = episode('first');
    final second = episode('second');
    final staleSource = source(first, 'alternative');
    final session = VideoPlaybackSession(
      initialItem: first,
      refresh: (item) async => item,
      negotiate: (item) async => [
        source(item, 'default'),
        if (item == first) staleSource,
      ],
      readPosition: () => Duration.zero,
    );
    await session.start(configure: nothing, open: ({resumeOverride}) async {});
    await session.switchItem(() async => second,
        prepareEngine: nothing,
        stopPrevious: ignoreStop,
        didSelect: () {},
        open: ({resumeOverride}) async {});
    await session.switchSource(staleSource,
        stopPrevious: ignoreStop,
        didSelect: () => fail('accepted source belonging to old episode'),
        open: ({resumeOverride}) async => fail('opened stale source'));
    expect(session.plan?.item, same(second));
  });
}

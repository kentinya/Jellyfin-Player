import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/https_video_track_wait.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_playback_host.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  const video = Tracks(video: [VideoTrack('1', null, null)]);
  late StreamController<Tracks> changes;
  late HttpsVideoTrackWait wait;

  void testWait(String name, WidgetTesterCallback check) {
    testWidgets(name, (tester) async {
      changes = StreamController<Tracks>.broadcast();
      wait = HttpsVideoTrackWait();
      try {
        await check(tester);
      } finally {
        await changes.close();
      }
    });
  }

  testWait('an already published track needs no subscription', (tester) async {
    await wait.wait(video, changes.stream);
    expect(changes.hasListener, isFalse);
  });

  testWait('ignore placeholders until a real video track appears',
      (tester) async {
    var done = false;
    final result =
        wait.wait(const Tracks(), changes.stream).then((_) => done = true);
    changes.add(const Tracks());
    await tester.pump(const Duration(seconds: 20));
    expect(done, isFalse);
    changes.add(video);
    await tester.pump();
    expect(done, isTrue);
    await result;
    expect(changes.hasListener, isFalse);
  });

  testWait('timeout is absolute even when track updates keep arriving',
      (tester) async {
    final result = expectLater(
      wait.wait(const Tracks(), changes.stream),
      throwsA(isA<JellyfinApiException>()
          .having((error) => error.message, 'message', '原片读取超时，未取得视频轨。')),
    );
    await tester.pump(const Duration(seconds: 74));
    changes.add(const Tracks());
    await tester.pump();
    expect(changes.hasListener, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(changes.hasListener, isFalse);
    await result;
  });

  testWait('cancellation wakes a silent stream immediately', (tester) async {
    final result = wait.wait(const Tracks(), changes.stream);
    await tester.pump(const Duration(seconds: 1));
    wait.cancel();
    await tester.pump();
    expect(changes.hasListener, isFalse);
    await result;
    await tester.pump(httpsVideoTrackTimeout);
  });

  testWait('window close interrupts waiting before the progress flush',
      (tester) async {
    final host = VideoPlaybackHost(stopMusic: () async {});
    addTearDown(host.dispose);
    host.closing.addListener(wait.cancel);
    final result = wait.wait(const Tracks(), changes.stream);
    host.beginClose();
    await tester.pump();
    expect(changes.hasListener, isFalse);
    await result;
  });

  testWait('a track stream error propagates without waiting for timeout',
      (tester) async {
    final error = StateError('tracks failed');
    final result = expectLater(
        wait.wait(const Tracks(), changes.stream), throwsA(same(error)));
    changes.addError(error);
    await tester.pump();
    expect(changes.hasListener, isFalse);
    await result;
  });

  test('skip audio-only metadata but allow for missing track information', () {
    PlaybackPlan plan(List<MediaTrackInfo> tracks) => PlaybackPlan(
          item: const JellyfinItem(id: 'v', name: 'v', type: 'Video'),
          mediaSourceId: 'source',
          tracks: tracks,
        );
    const audio = MediaTrackInfo(type: 'Audio');
    const picture = MediaTrackInfo(type: 'Video');
    expect(shouldWaitForVideoTracks(plan([audio])), isFalse);
    expect(shouldWaitForVideoTracks(plan([])), isTrue);
    expect(shouldWaitForVideoTracks(plan([audio, picture])), isTrue);
    expect(shouldWaitForVideoTracks(plan([picture])), isTrue);
  });
}

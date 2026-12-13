import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_audio_timing.dart';

void main() {
  test('preserves signed values and distinguishes unknown from zero', () {
    expect(VideoAudioTiming.milliseconds('-0.025'), -25);
    expect(VideoAudioTiming.milliseconds('+0.000'), 0);
    expect(VideoAudioTiming.milliseconds('NaN'), isNull);
    expect(VideoAudioTiming.milliseconds(''), isNull);
    expect(VideoAudioTiming.adjustment(-25), '声音提前 25 ms');
    expect(VideoAudioTiming.adjustment(25), '声音延后 25 ms');
  });

  test('writes only file-local delay and verifies signed readback', () async {
    final writes = <(String, String)>[];
    Future<bool> apply(int ms, String report) => VideoAudioTiming.apply(
          ms,
          isCurrent: () => true,
          write: (key, value) async => writes.add((key, value)),
          read: (key) async {
            expect(key, 'audio-delay');
            return report;
          },
        );
    expect(await apply(-25, '-0.025'), isTrue);
    expect(await apply(0, '0.000'), isTrue);
    expect(await apply(25, '-0.025'), isFalse);
    expect(await apply(2000, '2'), isFalse);
    expect(writes, [
      ('file-local-options/audio-delay', '-0.025'),
      ('file-local-options/audio-delay', '0.000'),
      ('file-local-options/audio-delay', '0.025'),
    ]);
  });

  test('abandoned playback does not read or confirm a stale delay', () async {
    var current = true;
    expect(
      await VideoAudioTiming.apply(
        25,
        isCurrent: () => current,
        write: (key, value) async => current = false,
        read: (_) async => throw StateError('stale playback read'),
      ),
      isFalse,
    );
  });
}

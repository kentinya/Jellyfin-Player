import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_pcm_recovery.dart';

void main() {
  test('requests shared PCM then reattaches the same track', () async {
    final writes = <(String, String)>[];
    expect(
        await requestDefaultVideoPcm(
          trackId: '3',
          isCurrent: () => true,
          write: (key, value) async {
            writes.add((key, value));
          },
        ),
        isTrue);
    expect(writes, [
      ('audio-spdif', ''),
      ('audio-exclusive', 'no'),
      ('audio-device', 'auto'),
      ('aid', 'no'),
      ('aid', '3'),
    ]);
  });

  test('a closed or superseded playback receives no more writes', () async {
    final writes = <String>[];
    expect(
        await requestDefaultVideoPcm(
          trackId: '3',
          isCurrent: () => writes.isEmpty,
          write: (key, _) async {
            writes.add(key);
          },
        ),
        isFalse);
    expect(writes, ['audio-spdif']);
  });

  test('restores selection even if detaching audio reports an error', () async {
    final writes = <String>[];
    await expectLater(
        requestDefaultVideoPcm(
          trackId: '3',
          isCurrent: () => true,
          write: (key, value) async {
            if (key != 'aid') return;
            writes.add(value);
            if (value == 'no') throw StateError('uncertain detach');
          },
        ),
        throwsStateError);
    expect(writes, ['no', '3']);
  });
}

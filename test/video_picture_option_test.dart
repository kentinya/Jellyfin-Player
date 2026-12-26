import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_picture_option.dart';

void main() {
  test('only confirmed inherited scalers interpret blank values as settings',
      () {
    for (final scaler in [
      VideoPictureOption.chroma,
      VideoPictureOption.downscale
    ]) {
      expect(scaler.normalize(''), isNull);
      expect(scaler.normalize('', optionType: 'Choice'), '');
      expect(scaler.normalize('n/a', optionType: 'Choice'), isNull);
      expect(scaler.normalize('mitchell'), 'mitchell');
    }
    expect(
        VideoPictureOption.gamut.normalize('', optionType: 'Choice'), isNull);
    expect(VideoPictureOption.gamut.normalize(' perceptual '), 'perceptual');
    expect(VideoPictureOption.dither.normalize('0'), 'auto');
  });

  test('restore original accepts an empty cscale value as valid', () async {
    String? applied;
    String? remembered;
    String value = 'ewa_lanczos';
    await chooseVideoPictureOption<String, String>(
      isCurrent: () => true,
      read: () async => value,
      original: '',
      choose: (original, current) async {
        expect(original, '');
        expect(current, 'ewa_lanczos');
        return 'original';
      },
      resolve: (choice, baseline) => baseline,
      rememberOriginal: (baseline) => remembered = baseline,
      write: (requested) async => value = requested,
      onApplied: (choice) => applied = choice,
      onFailure: () => fail('Should verify successfully'),
    );
    expect(value, '');
    expect(remembered, '');
    expect(applied, 'original');
  });

  test('a stale dialog never writes to the next playback entry', () async {
    var current = true;
    await chooseVideoPictureOption<String, String>(
      isCurrent: () => current,
      read: () async => 'mitchell',
      original: null,
      choose: (_, __) async {
        current = false;
        return 'lanczos';
      },
      resolve: (choice, _) => choice,
      rememberOriginal: (_) => fail('Should not mutate after entry change'),
      write: (_) async => fail('Should not write after entry change'),
      onApplied: (_) => fail('Should not announce success'),
      onFailure: () => fail('Should not announce failure'),
    );
  });

  test('a write without matching readback reports failure', () async {
    var failed = false;
    await chooseVideoPictureOption<String, String>(
      isCurrent: () => true,
      read: () async => 'auto',
      original: null,
      choose: (_, __) async => '8',
      resolve: (choice, _) => choice,
      rememberOriginal: (baseline) => expect(baseline, 'auto'),
      write: (requested) async => expect(requested, '8'),
      onApplied: (_) => fail('Should not claim confirmed output'),
      onFailure: () => failed = true,
    );
    expect(failed, isTrue);
  });
}

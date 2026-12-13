import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_picture_preset.dart';

const base = (scale: 'lanczos', chroma: '', deband: 'no');

void main() {
  test('restore keeps the exact original including inherited chroma', () {
    expect(VideoPicturePreset.original.resolve(base), base);
  });

  test('light changes only mismatched scaling options', () async {
    final writes = <String, String>{};
    expect(
      await applyPicturePreset(
          previous: base,
          target: VideoPicturePreset.light.resolve(base),
          isCurrent: () => true,
          write: (key, value) async {
            writes[key] = value;
            return true;
          }),
      PicturePresetResult.applied,
    );
    expect(writes, {'scale': 'bilinear', 'cscale': 'bilinear'});
  });

  test('unconfirmed write rolls back all attempted values in reverse',
      () async {
    final writes = <String>[];
    expect(
      await applyPicturePreset(
          previous: base,
          target: VideoPicturePreset.detail.resolve(base),
          isCurrent: () => true,
          write: (key, value) async {
            writes.add('$key:$value');
            return key != 'cscale' || value != 'ewa_lanczos';
          }),
      PicturePresetResult.restored,
    );
    expect(writes, [
      'scale:ewa_lanczos',
      'cscale:ewa_lanczos',
      'cscale:',
      'scale:lanczos'
    ]);
  });

  test('stale playback does not write options', () async {
    expect(
      await applyPicturePreset(
          previous: base,
          target: VideoPicturePreset.detail.resolve(base),
          isCurrent: () => false,
          write: (_, __) async => fail('no write should start')),
      PicturePresetResult.interrupted,
    );
  });
}

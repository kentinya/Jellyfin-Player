import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_picture_option.dart';
import 'package:jellyfin_universal_player/video_picture_preset.dart';

const base = {
  VideoPictureOption.scale: 'lanczos',
  VideoPictureOption.chroma: '',
  VideoPictureOption.deband: 'no',
  VideoPictureOption.downscale: '',
  VideoPictureOption.dither: '10',
  VideoPictureOption.tone: 'bt.2446a',
  VideoPictureOption.gamut: 'relative',
};

void main() {
  test(
      'Windows presets cover six renderer options without touching tone mapping',
      () {
    const expectedOptions = [
      VideoPictureOption.scale,
      VideoPictureOption.chroma,
      VideoPictureOption.deband,
      VideoPictureOption.downscale,
      VideoPictureOption.dither,
      VideoPictureOption.gamut,
    ];
    for (final preset in VideoPicturePreset.values) {
      final target = preset.resolve(base, windows: true);
      expect(target.keys, unorderedEquals(expectedOptions),
          reason: preset.name);
    }
    expect(
      VideoPicturePreset.balanced.resolve(base, windows: true),
      {
        VideoPictureOption.scale: 'lanczos',
        VideoPictureOption.chroma: 'mitchell',
        VideoPictureOption.deband: 'no',
        VideoPictureOption.downscale: 'mitchell',
        VideoPictureOption.dither: 'auto',
        VideoPictureOption.gamut: 'auto',
      },
    );
  });

  test('matching a Windows preset uses all six renderer settings', () {
    final detail = VideoPicturePreset.detail.resolve(base, windows: true);
    expect(VideoPicturePreset.match(detail, windows: true),
        VideoPicturePreset.detail);
    final manual = {...detail, VideoPictureOption.gamut: 'clip'};
    expect(VideoPicturePreset.match(manual, windows: true), isNull);
    expect(VideoPicturePreset.match({}, windows: true), isNull);
  });

  test('applying and restoring a preset preserves exact original values',
      () async {
    final current = Map.of(base);
    final writes = <VideoPictureOption>[];
    Future<bool> write(VideoPictureOption option, String value) async {
      writes.add(option);
      current[option] = value;
      return true;
    }

    final detail = VideoPicturePreset.detail.resolve(base, windows: true);
    expect(
      await applyPicturePreset(
        previous: Map.of(current),
        target: detail,
        isCurrent: () => true,
        write: write,
      ),
      PicturePresetResult.applied,
    );
    expect(current, {...base, ...detail});
    expect(writes, unorderedEquals(VideoPicturePreset.options(windows: true)));

    expect(
      await applyPicturePreset(
        previous: Map.of(current),
        target: VideoPicturePreset.original.resolve(base, windows: true),
        isCurrent: () => true,
        write: write,
      ),
      PicturePresetResult.applied,
    );
    expect(current, base); // Includes inherited scalers and fixed dither depth.
  });

  test('other desktop platforms keep the original three-parameter presets', () {
    expect(VideoPicturePreset.balanced.resolve(base, windows: false), {
      VideoPictureOption.scale: 'lanczos',
      VideoPictureOption.chroma: 'bilinear',
      VideoPictureOption.deband: 'no',
    });
    expect(VideoPicturePreset.original.resolve(base, windows: false), {
      VideoPictureOption.scale: 'lanczos',
      VideoPictureOption.chroma: '',
      VideoPictureOption.deband: 'no',
    });
  });

  test('preset skips options that already have the requested value', () async {
    final writes = <VideoPictureOption>[];
    final balanced = VideoPicturePreset.balanced.resolve(base, windows: true);
    expect(
      await applyPicturePreset(
        previous: base,
        target: balanced,
        isCurrent: () => true,
        write: (key, value) async {
          writes.add(key);
          return true;
        },
      ),
      PicturePresetResult.applied,
    );
    expect(
        writes,
        unorderedEquals([
          VideoPictureOption.chroma,
          VideoPictureOption.downscale,
          VideoPictureOption.dither,
          VideoPictureOption.gamut,
        ]));
  });

  test('late rejected gamut write rolls back all attempted options in reverse',
      () async {
    final current = Map.of(base);
    final writes = <VideoPictureOption>[];
    final target = VideoPicturePreset.detail.resolve(base, windows: true);
    expect(
      await applyPicturePreset(
        previous: base,
        target: target,
        isCurrent: () => true,
        write: (key, value) async {
          writes.add(key);
          current[key] = value;
          return key != VideoPictureOption.gamut || value != 'perceptual';
        },
      ),
      PicturePresetResult.restored,
    );
    expect(writes, [...target.keys, ...target.keys.toList().reversed]);
    expect(current, base);
  });

  test('unconfirmed rollback does not report success', () async {
    expect(
      await applyPicturePreset(
        previous: base,
        target: VideoPicturePreset.detail.resolve(base, windows: true),
        isCurrent: () => true,
        write: (key, _) async => key != VideoPictureOption.gamut,
      ),
      PicturePresetResult.recoveryUnconfirmed,
    );
  });

  test('stale playback does not write options', () async {
    expect(
      await applyPicturePreset(
        previous: base,
        target: VideoPicturePreset.detail.resolve(base, windows: true),
        isCurrent: () => false,
        write: (_, __) async => fail('no write should start'),
      ),
      PicturePresetResult.interrupted,
    );
  });

  test('entry change during a write stops both further writes and rollback',
      () async {
    var current = true;
    final writes = <VideoPictureOption>[];
    expect(
      await applyPicturePreset(
        previous: base,
        target: VideoPicturePreset.detail.resolve(base, windows: true),
        isCurrent: () => current,
        write: (option, _) async {
          writes.add(option);
          current = false;
          return false;
        },
      ),
      PicturePresetResult.interrupted,
    );
    expect(writes, [VideoPictureOption.scale]);
  });
}

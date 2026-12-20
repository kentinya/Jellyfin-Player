import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_quality.dart';

void main() {
  test('native gpu-next picture adjustments do not resize Flutter textures', () async {
    final values = {
      'current-vo': 'libmpv',
      'options/scale': 'bilinear',
      'options/deband': 'no',
      'options/dither-depth': 'auto',
      'options/target-trc': 'srgb',
    };
    final controller = MobilePictureQuality(
      current: () => true,
      read: (key) async => values[key] ?? '',
      write: (key, value) async { values[key] = value; },
      originalSize: () => null,
      targetSize: () => null,
      resize: (_) async => throw StateError('unexpected resize'),
      renderer: 'libmpv',
      resizeTexture: false,
    );
    expect(await controller.apply(MobilePicturePreset.detail.options),
        MobilePictureResult.applied);
    expect(values['options/scale'], 'ewa_lanczos');
    expect(values['options/target-trc'], 'srgb');
    expect(controller.alignsTexture, isFalse);
  });

  test('render buffer follows physical viewport with aspect and pixel cap', () {
    expect(mobilePictureFit(width: 1200, height: 2400, aspect: 16 / 9),
        (width: 1200, height: 674));
    expect(mobilePictureFit(width: 3840, height: 2160, aspect: 16 / 9),
        (width: 2560, height: 1440));
    expect(mobilePictureFit(width: 1920, height: 1080, aspect: double.nan),
        isNull);
  });

  final baseline = <String, String>{
    'current-vo': 'gpu',
    'options/scale': 'bilinear',
    'options/dscale': '',
    'options/cscale': '',
    'options/deband': 'no',
    'options/dither-depth': 'auto',
    'options/target-trc': 'srgb',
  };
  late Map<String, String> properties;
  late MobilePictureSize target;
  late List<MobilePictureSize> sizes;
  late String? rejectOption;
  late bool rejectSize, alive;
  late MobilePictureQuality controller;

  const original = (width: 1920, height: 1080);
  setUp(() {
    properties = Map.of(baseline);
    target = (width: 2560, height: 1440);
    sizes = [];
    rejectOption = null;
    rejectSize = false;
    alive = true;
    controller = MobilePictureQuality(
      current: () => alive,
      read: (key) async => properties[key] ?? '',
      write: (key, value) async {
        if (key == rejectOption && value != baseline[key]) return;
        properties[key] = value;
      },
      originalSize: () => original,
      targetSize: () => target,
      resize: (size) async {
        sizes.add(size);
        return !rejectSize || size == original;
      },
    );
  });

  test(
      'GPU preset actually asks for display-sized texture and restores all fields',
      () async {
    expect((await controller.snapshot())?.unchanged, isTrue);
    expect(await controller.apply(MobilePicturePreset.detail.options),
        MobilePictureResult.applied);
    expect(properties['options/scale'], 'ewa_lanczos');
    expect(properties['options/cscale'], 'ewa_lanczos');
    expect(properties['options/deband'], 'yes');
    expect(properties['options/target-trc'], 'srgb');
    expect(sizes, [target]);
    target = (width: 1280, height: 720);
    await controller.updateViewport();
    expect(sizes.last, target);
    expect(await controller.apply(const {}, restoreDefault: true),
        MobilePictureResult.applied);
    expect(sizes.last, original);
    expect(properties, baseline);
  });

  test('deband alone and unsafe or bypass renderers never trigger resizing',
      () async {
    expect(await controller.apply({MobilePictureField.deband: 'yes'}),
        MobilePictureResult.applied);
    expect(sizes, isEmpty);
    properties['current-vo'] = 'mediacodec_embed';
    expect(await controller.snapshot(), isNull);
    expect(await controller.apply(MobilePicturePreset.detail.options),
        MobilePictureResult.unsupported);
    expect(sizes, isEmpty);
  });

  test('rejected option or texture size restores exact previous settings',
      () async {
    rejectOption = 'options/cscale';
    expect(await controller.apply(MobilePicturePreset.detail.options),
        MobilePictureResult.rolledBack);
    expect(properties, baseline);
    expect(sizes, isEmpty);
    rejectOption = null;
    rejectSize = true;
    expect(await controller.apply(MobilePicturePreset.detail.options),
        MobilePictureResult.rolledBack);
    expect(properties, baseline);
    expect(sizes, [target, original]);
  });
}

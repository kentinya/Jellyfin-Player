import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_quality.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_shader.dart';

void main() {
  test('the four presets have exact, complete mpv options', () {
    expect(MobilePicturePreset.values.map((preset) => preset.label),
        ['省电', '均衡', '高画质', '极致']);
    expect(
      MobilePicturePreset.values.map((preset) => preset.mpvOptions),
      [
        {
          'scale': 'bilinear',
          'dscale': 'hermite',
          'cscale': 'bilinear',
          'deband': 'no',
          'dither-depth': 'auto',
          'hdr-compute-peak': 'no',
        },
        {
          'scale': 'lanczos',
          'dscale': 'mitchell',
          'cscale': 'mitchell',
          'deband': 'no',
          'dither-depth': 'auto',
          'hdr-compute-peak': 'auto',
        },
        {
          'scale': 'ewa_lanczos',
          'dscale': 'mitchell',
          'cscale': 'ewa_lanczos',
          'deband': 'yes',
          'dither-depth': 'auto',
          'hdr-compute-peak': 'auto',
        },
        {
          'scale': 'ewa_lanczos',
          'dscale': 'lanczos',
          'cscale': 'ewa_lanczos',
          'deband': 'yes',
          'dither-depth': 'auto',
          'hdr-compute-peak': 'auto',
        },
      ],
    );
  });

  test('native gpu-next picture adjustments do not resize Flutter textures',
      () async {
    final values = {
      'current-vo': 'libmpv',
      'options/scale': 'bilinear',
      'options/deband': 'no',
      'options/dither-depth': 'auto',
      'options/hdr-compute-peak': 'auto',
      'options/target-trc': 'srgb',
    };
    final controller = MobilePictureQuality(
      current: () => true,
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        values[key] = value;
      },
      originalSize: () => null,
      targetSize: () => null,
      resize: (_) async => throw StateError('unexpected resize'),
      renderer: 'libmpv',
      resizeTexture: false,
    );
    expect(await controller.apply(MobilePicturePreset.ultimate.options),
        MobilePictureResult.applied);
    expect(values['options/scale'], 'ewa_lanczos');
    expect(values['options/target-trc'], 'srgb');
    expect(values['options/dither-depth'], 'auto');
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
    'options/hdr-compute-peak': 'auto',
    'options/target-trc': 'srgb',
  };
  late Map<String, String> properties;
  late MobilePictureSize target;
  late List<MobilePictureSize> sizes;
  late String? rejectOption;
  late bool rejectSize, alive;
  late bool rejectShader, rejectShaderRemoval, failDuringEnable;
  late Set<String> shaderPaths;
  late List<MobilePictureResult> shaderRecoveries;
  late int released;
  late MobilePictureQuality controller;

  const original = (width: 1920, height: 1080);
  setUp(() {
    properties = Map.of(baseline);
    target = (width: 2560, height: 1440);
    sizes = [];
    rejectOption = null;
    rejectSize = false;
    rejectShader = rejectShaderRemoval = failDuringEnable = false;
    shaderPaths = {'/other.glsl'};
    shaderRecoveries = [];
    released = 0;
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
      changeShader: (path, enabled) async {
        if (enabled) {
          shaderPaths.add(path);
          if (failDuringEnable) controller.reportShaderFailure();
          // The operation can change mpv despite an unconfirmed readback.
          return !rejectShader;
        }
        if (rejectShaderRemoval) return false;
        shaderPaths.remove(path);
        return true;
      },
      onShaderFailure: shaderRecoveries.add,
    );
  });
  tearDown(() => controller.dispose());

  MobilePictureShader shader() =>
      MobilePictureShader('test.glsl', '/test.glsl', () async => released++);

  test(
      'switching all tiers overrides prior settings and restores exact defaults',
      () async {
    properties['options/dither-depth'] = '10';
    properties['options/hdr-compute-peak'] = 'yes';
    final initial = Map.of(properties);
    for (final preset in MobilePicturePreset.values) {
      expect(
          await controller.apply(preset.options), MobilePictureResult.applied);
      expect(properties, {
        ...initial,
        ...preset.mpvOptions
            .map((key, value) => MapEntry('options/$key', value)),
      });
      expect((await controller.snapshot())?.preset, preset);
    }
    expect(await controller.apply(const {}, restoreDefault: true),
        MobilePictureResult.applied);
    expect(properties, initial);
  });

  test('a rejected HDR peak change rolls back the other options too', () async {
    final before = {...baseline, 'options/dither-depth': '10'};
    properties = Map.of(before);
    rejectOption = 'options/hdr-compute-peak';
    expect(await controller.apply(MobilePicturePreset.powerSaving.options),
        MobilePictureResult.rolledBack);
    expect(properties, before);
    expect(sizes, isEmpty);
  });

  test('Shader is opt-in and only the managed hook is removed on tier change',
      () async {
    expect(await controller.installShader(shader()),
        MobilePictureResult.unsupported);
    expect(released, 1);
    await controller.apply(MobilePicturePreset.ultimate.options);
    expect(controller.shaderName.value, isNull);
    expect(
        await controller.installShader(shader()), MobilePictureResult.applied);
    expect(controller.shaderName.value, 'test.glsl');
    expect(shaderPaths, {'/other.glsl', '/test.glsl'});
    await controller.apply(MobilePicturePreset.ultimate.options);
    expect(released, 1);
    expect(await controller.apply(MobilePicturePreset.highQuality.options),
        MobilePictureResult.applied);
    expect(controller.shaderName.value, isNull);
    expect(shaderPaths, {'/other.glsl'});
    expect(released, 2);
  });

  test('restore removes the managed hook even if the baseline matches extreme',
      () async {
    properties.addAll(MobilePicturePreset.ultimate.mpvOptions
        .map((key, value) => MapEntry('options/$key', value)));
    expect(
        await controller.installShader(shader()), MobilePictureResult.applied);
    expect(await controller.apply(const {}, restoreDefault: true),
        MobilePictureResult.applied);
    expect(shaderPaths, {'/other.glsl'});
    expect((await controller.snapshot())?.unchanged, isTrue);
    expect(released, 1);
  });

  test('Shader readback or compilation failure leaves the extreme tier intact',
      () async {
    await controller.apply(MobilePicturePreset.ultimate.options);
    final extreme = Map.of(properties);
    rejectShader = true;
    expect(await controller.installShader(shader()),
        MobilePictureResult.rolledBack);
    rejectShader = false;
    failDuringEnable = true;
    expect(await controller.installShader(shader()),
        MobilePictureResult.rolledBack);
    failDuringEnable = false;
    expect(
        await controller.installShader(shader()), MobilePictureResult.applied);
    controller.reportShaderFailure();
    await Future<void>.delayed(Duration.zero);
    expect(shaderRecoveries, [MobilePictureResult.applied]);
    expect(shaderPaths, {'/other.glsl'});
    expect(released, 3);
    expect(controller.shaderName.value, isNull);
    expect(properties, extreme);
  });

  test('unconfirmed Shader removal rolls a tier switch back', () async {
    await controller.apply(MobilePicturePreset.ultimate.options);
    final extreme = Map.of(properties);
    await controller.installShader(shader());
    rejectShaderRemoval = true;
    expect(await controller.apply(MobilePicturePreset.highQuality.options),
        MobilePictureResult.rolledBack);
    expect(properties, extreme);
    expect(shaderPaths, {'/other.glsl', '/test.glsl'});
    expect(released, 0);
  });

  test(
      'GPU preset actually asks for display-sized texture and restores all fields',
      () async {
    expect((await controller.snapshot())?.unchanged, isTrue);
    expect(await controller.apply(MobilePicturePreset.ultimate.options),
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
    expect(await controller.apply(MobilePicturePreset.ultimate.options),
        MobilePictureResult.unsupported);
    expect(sizes, isEmpty);
  });

  test('rejected option or texture size restores exact previous settings',
      () async {
    rejectOption = 'options/cscale';
    expect(await controller.apply(MobilePicturePreset.ultimate.options),
        MobilePictureResult.rolledBack);
    expect(properties, baseline);
    expect(sizes, isEmpty);
    rejectOption = null;
    rejectSize = true;
    expect(await controller.apply(MobilePicturePreset.ultimate.options),
        MobilePictureResult.rolledBack);
    expect(properties, baseline);
    expect(sizes, [target, original]);
  });
}

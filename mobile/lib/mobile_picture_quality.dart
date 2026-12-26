import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'mobile_picture_shader.dart';

enum MobilePictureField {
  upscale('scale', '放大', {
    'bilinear': '双线性',
    'lanczos': 'Lanczos',
    'ewa_lanczos': 'EWA Lanczos',
  }),
  downscale('dscale', '缩小', {
    'hermite': 'Hermite',
    'mitchell': 'Mitchell',
    'lanczos': 'Lanczos',
  }),
  chroma('cscale', '色度重建', {
    'bilinear': '双线性',
    'mitchell': 'Mitchell',
    'ewa_lanczos': 'EWA Lanczos',
  }),
  deband('deband', '去色带', {'no': '关', 'yes': '开'}),
  dither('dither-depth', '输出抖动', {'auto': '跟随输出'}),
  hdrPeak('hdr-compute-peak', 'HDR 动态峰值检测', {
    'no': '关',
    'auto': '自动',
    'yes': '开',
  });

  const MobilePictureField(this.option, this.label, this.choices);
  final String option, label;
  final Map<String, String> choices;

  static const manual = [upscale, downscale, chroma, deband];
}

enum MobilePicturePreset {
  powerSaving('省电', '双线性放大和色度重建，关闭去色带与 HDR 动态峰值检测', {
    MobilePictureField.upscale: 'bilinear',
    MobilePictureField.downscale: 'hermite',
    MobilePictureField.chroma: 'bilinear',
    MobilePictureField.deband: 'no',
    MobilePictureField.dither: 'auto',
    MobilePictureField.hdrPeak: 'no',
  }),
  balanced('均衡', 'Lanczos 放大，Mitchell 缩小和色度重建，关闭去色带', {
    MobilePictureField.upscale: 'lanczos',
    MobilePictureField.downscale: 'mitchell',
    MobilePictureField.chroma: 'mitchell',
    MobilePictureField.deband: 'no',
    MobilePictureField.dither: 'auto',
    MobilePictureField.hdrPeak: 'auto',
  }),
  highQuality('高画质', 'EWA Lanczos 放大和色度重建，开启去色带', {
    MobilePictureField.upscale: 'ewa_lanczos',
    MobilePictureField.downscale: 'mitchell',
    MobilePictureField.chroma: 'ewa_lanczos',
    MobilePictureField.deband: 'yes',
    MobilePictureField.dither: 'auto',
    MobilePictureField.hdrPeak: 'auto',
  }),
  ultimate('极致', '在高画质基础上改用 Lanczos 缩小，可选本地 Shader', {
    MobilePictureField.upscale: 'ewa_lanczos',
    MobilePictureField.downscale: 'lanczos',
    MobilePictureField.chroma: 'ewa_lanczos',
    MobilePictureField.deband: 'yes',
    MobilePictureField.dither: 'auto',
    MobilePictureField.hdrPeak: 'auto',
  });

  const MobilePicturePreset(this.label, this.description, this.options);
  final String label, description;
  final MobilePictureOptions options;

  Map<String, String> get mpvOptions =>
      options.map((field, value) => MapEntry(field.option, value));

  bool matches(MobilePictureOptions actual) =>
      options.entries.every((entry) => actual[entry.key] == entry.value);
}

typedef MobilePictureSize = ({int width, int height});
typedef MobilePictureOptions = Map<MobilePictureField, String>;

/// Fit to physical display pixels without changing aspect ratio or forcing a
/// costly 4K intermediate. Flutter may still perform the final tiny resize.
MobilePictureSize? mobilePictureFit(
    {required double width, required double height, required double aspect}) {
  if (!width.isFinite ||
      !height.isFinite ||
      !aspect.isFinite ||
      width < 32 ||
      height < 32 ||
      aspect < .18 ||
      aspect > 5.55) {
    return null;
  }
  final w = math.min(width, height * aspect);
  final h = w / aspect;
  final factor = math.min(1.0, math.sqrt((2560 * 1440) / (w * h)));
  // Leave the last step non-fractional and compatible with even buffers.
  final output = (
    width: (w * factor / 2).floor() * 2,
    height: (h * factor / 2).floor() * 2
  );
  return output.width < 32 || output.height < 32 ? null : output;
}

class MobilePictureSnapshot {
  const MobilePictureSnapshot(this.actual, this.original, this.target);
  final MobilePictureOptions actual, original;
  final MobilePictureSize? target;
  bool get unchanged => original.entries.every((e) => actual[e.key] == e.value);
  MobilePicturePreset? get preset => MobilePicturePreset.values
      .where((preset) => preset.matches(actual))
      .firstOrNull;
}

enum MobilePictureResult { applied, unsupported, rolledBack, uncertain }

/// Video-only renderer transaction. It never changes decoding, output format,
/// the HDR tone mapping algorithm or server policy.
class MobilePictureQuality {
  MobilePictureQuality({
    required this.current,
    required this.read,
    required this.write,
    required this.originalSize,
    required this.targetSize,
    required this.resize,
    this.renderer = 'gpu',
    this.resizeTexture = true,
    this.changeShader,
    this.shaderCurrent,
    this.onShaderFailure,
  });

  final bool Function() current;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final MobilePictureSize? Function() originalSize, targetSize;
  final Future<bool> Function(MobilePictureSize) resize;
  final String renderer;
  final bool resizeTexture;
  final Future<bool> Function(String path, bool enabled)? changeShader;
  final bool Function()? shaderCurrent;
  final void Function(MobilePictureResult)? onShaderFailure;

  MobilePictureOptions? _baseline;
  MobilePictureSize? _target;
  bool _sizing = false, _busy = false;
  bool _disposed = false, _shaderFailed = false;
  MobilePictureShader? _shader;
  final _shaderName = ValueNotifier<String?>(null);

  bool get alignsTexture => _sizing;
  bool get supportsShader => changeShader != null;
  ValueListenable<String?> get shaderName => _shaderName;

  bool get _canChangeShader => !_disposed && (shaderCurrent ?? current)();

  Future<MobilePictureSnapshot?> snapshot() => _snapshot(current);

  Future<MobilePictureSnapshot?> _snapshot(bool Function() active) async {
    if (_disposed || !active()) return null;
    try {
      if ((await read('current-vo')).trim() != renderer || !active()) {
        return null;
      }
      final options = Map<MobilePictureField, String>.fromEntries(
        await Future.wait(MobilePictureField.values.map(
          (field) async =>
              MapEntry(field, (await read('options/${field.option}')).trim()),
        )),
      );
      // Empty is valid for mpv's inherited dscale/cscale defaults. Reject an
      // unknown mandatory setting rather than inventing a baseline.
      if (_disposed ||
          !active() ||
          options[MobilePictureField.upscale]!.isEmpty ||
          !MobilePictureField.deband.choices
              .containsKey(options[MobilePictureField.deband]) ||
          options[MobilePictureField.dither]!.isEmpty ||
          !MobilePictureField.hdrPeak.choices
              .containsKey(options[MobilePictureField.hdrPeak])) {
        return null;
      }
      return MobilePictureSnapshot(Map.unmodifiable(options),
          _baseline ??= Map.unmodifiable(options), _target);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _setShader(MobilePictureShader shader, bool enabled) async {
    if (!_canChangeShader) return false;
    try {
      return await changeShader?.call(shader.path, enabled) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _forgetShader(MobilePictureShader shader) async {
    if (!identical(_shader, shader)) return;
    _shader = null;
    _shaderFailed = false;
    if (!_disposed) _shaderName.value = null;
    await shader.release();
  }

  /// Consumes the staged file, including on rejection. Readback confirms list
  /// membership, not compilation: conditional hooks may only run much later.
  Future<MobilePictureResult> installShader(MobilePictureShader shader) async {
    if (!supportsShader || _busy || !_canChangeShader || _shader != null) {
      await shader.release();
      return MobilePictureResult.unsupported;
    }
    _busy = true;
    try {
      final before = await _snapshot(() => _canChangeShader);
      if (before?.preset != MobilePicturePreset.ultimate || !_canChangeShader) {
        await shader.release();
        return MobilePictureResult.unsupported;
      }
      _shader = shader;
      final enabled = await _setShader(shader, true);
      if (!_canChangeShader) return MobilePictureResult.unsupported;
      if (enabled && !_shaderFailed) {
        _shaderName.value = shader.name;
        return MobilePictureResult.applied;
      }
      if (await _setShader(shader, false)) {
        await _forgetShader(shader);
        return MobilePictureResult.rolledBack;
      }
      if (!_disposed) _shaderName.value = shader.name;
      return MobilePictureResult.uncertain;
    } finally {
      _finishChange();
    }
  }

  Future<MobilePictureResult> removeShader() async {
    final shader = _shader;
    if (shader == null || _busy || !_canChangeShader) {
      return MobilePictureResult.unsupported;
    }
    _busy = true;
    try {
      if (!await _setShader(shader, false)) {
        return MobilePictureResult.uncertain;
      }
      await _forgetShader(shader);
      return MobilePictureResult.applied;
    } finally {
      // Errors logged while stopping this hook must not repeatedly retry an
      // unconfirmed removal in the background.
      _shaderFailed = false;
      _finishChange();
    }
  }

  void reportShaderFailure() {
    if (_disposed || _shader == null) return;
    _shaderFailed = true;
    if (!_busy) _finishChange();
  }

  void _finishChange() {
    _busy = false;
    if (_shaderFailed && _canChangeShader) {
      _shaderFailed = false;
      unawaited(removeShader().then((result) {
        if (!_disposed) onShaderFailure?.call(result);
      }));
    }
  }

  /// The owner calls this after the playback engine releases its shaders.
  Future<void> dispose() async {
    _disposed = true;
    _shaderName.dispose();
    final shader = _shader;
    if (shader != null) await _forgetShader(shader);
  }

  Future<bool> _writeChecked(MobilePictureField field, String value) async {
    if (!current()) return false;
    try {
      final name = 'options/${field.option}';
      await write(name, value);
      return current() && (await read(name)).trim() == value;
    } catch (_) {
      return false;
    }
  }

  bool _usesCustomScale(MobilePictureOptions options) {
    final baseline = _baseline!;
    return options[MobilePictureField.upscale] !=
            baseline[MobilePictureField.upscale] ||
        options[MobilePictureField.downscale] !=
            baseline[MobilePictureField.downscale];
  }

  Future<MobilePictureResult> apply(MobilePictureOptions requested,
      {bool restoreDefault = false}) async {
    if (_disposed || _busy || !current()) {
      return MobilePictureResult.unsupported;
    }
    _busy = true;
    try {
      final before = await snapshot();
      if (before == null || !current()) return MobilePictureResult.unsupported;
      if (!restoreDefault &&
          requested.entries.any((e) =>
              !e.key.choices.containsKey(e.value) &&
              before.original[e.key] != e.value)) {
        return MobilePictureResult.unsupported;
      }
      final wanted =
          restoreDefault ? before.original : {...before.actual, ...requested};
      // The Android native window already supplies the real drawable size.
      final scale = resizeTexture && _usesCustomScale(wanted);
      final previousSize = _target ?? originalSize();
      final nextSize = scale ? targetSize() : originalSize();
      if ((scale || _sizing) && (nextSize == null || previousSize == null)) {
        return MobilePictureResult.unsupported;
      }
      final applied = <MobilePictureField>[];
      bool resized = false;
      Future<MobilePictureResult> undo({bool shaderRestored = true}) async {
        if (!current()) return MobilePictureResult.unsupported;
        var okay = shaderRestored;
        for (final item in applied.reversed) {
          if (!await _writeChecked(item, before.actual[item]!)) okay = false;
        }
        if (resized && previousSize != null && current()) {
          try {
            if (!await resize(previousSize)) okay = false;
          } catch (_) {
            okay = false;
          }
        }
        return okay && current()
            ? MobilePictureResult.rolledBack
            : MobilePictureResult.uncertain;
      }

      for (final field in MobilePictureField.values) {
        if (wanted[field] == before.actual[field]) continue;
        applied.add(field);
        if (!await _writeChecked(field, wanted[field]!)) return await undo();
      }
      if ((scale || _sizing) && nextSize != null && nextSize != previousSize) {
        resized = true;
        try {
          if (!await resize(nextSize)) return await undo();
        } catch (_) {
          return await undo();
        }
      }
      if (!current()) return MobilePictureResult.unsupported;
      final shader = _shader;
      if (shader != null &&
          (restoreDefault || !MobilePicturePreset.ultimate.matches(wanted))) {
        if (!await _setShader(shader, false)) {
          return await undo(shaderRestored: await _setShader(shader, true));
        }
        await _forgetShader(shader);
      }
      if (!current()) return MobilePictureResult.unsupported;
      _sizing = scale;
      _target = scale ? nextSize : null;
      return MobilePictureResult.applied;
    } finally {
      _finishChange();
    }
  }

  Future<void> updateViewport() async {
    if (_disposed || !_sizing || _busy || !current()) return;
    final next = targetSize();
    final previous = _target;
    if (next == null || previous == null || next == previous) return;
    _busy = true;
    try {
      if (await resize(next) && current()) {
        _target = next;
      } else if (current()) {
        await resize(previous);
      }
    } catch (_) {
      if (current()) {
        try {
          await resize(previous);
        } catch (_) {}
      }
    } finally {
      _finishChange();
    }
  }
}

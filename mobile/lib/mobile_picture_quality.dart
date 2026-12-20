import 'dart:math' as math;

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
  dither('dither-depth', '输出抖动', {'no': '关', '8': '8-bit 抖动'});

  const MobilePictureField(this.option, this.label, this.choices);
  final String option, label;
  final Map<String, String> choices;
}

enum MobilePicturePreset {
  balanced('均衡', 'Lanczos 放大，Mitchell 缩小，低开销色度重建', {
    MobilePictureField.upscale: 'lanczos',
    MobilePictureField.downscale: 'mitchell',
    MobilePictureField.chroma: 'bilinear',
    MobilePictureField.deband: 'no',
  }),
  detail('细节', 'EWA Lanczos、去色带和 8-bit 抖动，更耗 GPU', {
    MobilePictureField.upscale: 'ewa_lanczos',
    MobilePictureField.downscale: 'lanczos',
    MobilePictureField.chroma: 'ewa_lanczos',
    MobilePictureField.deband: 'yes',
    MobilePictureField.dither: '8',
  });

  const MobilePicturePreset(this.label, this.description, this.options);
  final String label, description;
  final Map<MobilePictureField, String> options;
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
}

enum MobilePictureResult { applied, unsupported, rolledBack, uncertain }

/// Video-only renderer transaction. It can change scaling or shader options
/// but never changes video/audio decoding, HDR tone mapping or server policy.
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
  });

  final bool Function() current;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final MobilePictureSize? Function() originalSize, targetSize;
  final Future<bool> Function(MobilePictureSize) resize;
  final String renderer;
  final bool resizeTexture;

  MobilePictureOptions? _baseline;
  MobilePictureSize? _target;
  bool _sizing = false, _busy = false;

  bool get alignsTexture => _sizing;

  Future<MobilePictureSnapshot?> snapshot() async {
    if (!current()) return null;
    try {
      if ((await read('current-vo')).trim() != renderer || !current()) return null;
      final options = Map<MobilePictureField, String>.fromEntries(
        await Future.wait(MobilePictureField.values.map(
          (field) async =>
              MapEntry(field, (await read('options/${field.option}')).trim()),
        )),
      );
      // Empty is valid for mpv's inherited dscale/cscale defaults. Reject an
      // unknown mandatory setting rather than inventing a baseline.
      if (!current() ||
          options[MobilePictureField.upscale]!.isEmpty ||
          !const {'no', 'yes'}.contains(options[MobilePictureField.deband]) ||
          options[MobilePictureField.dither]!.isEmpty) {
        return null;
      }
      return MobilePictureSnapshot(Map.unmodifiable(options),
          _baseline ??= Map.unmodifiable(options), _target);
    } catch (_) {
      return null;
    }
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
    if (_busy || !current()) return MobilePictureResult.unsupported;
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
      Future<MobilePictureResult> undo() async {
        if (!current()) return MobilePictureResult.unsupported;
        var okay = true;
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
      _sizing = scale;
      _target = scale ? nextSize : null;
      return MobilePictureResult.applied;
    } finally {
      _busy = false;
    }
  }

  Future<void> updateViewport() async {
    if (!_sizing || _busy || !current()) return;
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
      _busy = false;
    }
  }
}

import 'video_picture_option.dart';

typedef PicturePresetSettings = Map<VideoPictureOption, String>;

enum VideoPicturePreset {
  original('默认（还原）', '恢复本次播放原始画质设置', '恢复本次播放原来的三项设置', {}),
  light(
    '轻量',
    '双线性放大与色度 · Hermite 缩小 · 自动色域 · 关闭去色带和抖动',
    '双线性放大与色度重建，关闭去色带',
    {
      VideoPictureOption.scale: 'bilinear',
      VideoPictureOption.chroma: 'bilinear',
      VideoPictureOption.deband: 'no',
      VideoPictureOption.downscale: 'hermite',
      VideoPictureOption.dither: 'no',
      VideoPictureOption.gamut: 'auto',
    },
  ),
  balanced(
    '均衡',
    'Lanczos 放大 · Mitchell 缩小与色度 · 自动色域 · 关闭去色带、自动抖动',
    'Lanczos 放大、双线性色度重建，关闭去色带',
    {
      VideoPictureOption.scale: 'lanczos',
      VideoPictureOption.chroma: 'mitchell',
      VideoPictureOption.deband: 'no',
      VideoPictureOption.downscale: 'mitchell',
      VideoPictureOption.dither: 'auto',
      VideoPictureOption.gamut: 'auto',
    },
  ),
  detail(
    '细节',
    'EWA Lanczos 放大与色度 · Lanczos 缩小 · 感知色域 · 开启去色带、自动抖动',
    'EWA Lanczos 放大与色度重建，开启去色带',
    {
      VideoPictureOption.scale: 'ewa_lanczos',
      VideoPictureOption.chroma: 'ewa_lanczos',
      VideoPictureOption.deband: 'yes',
      VideoPictureOption.downscale: 'lanczos',
      VideoPictureOption.dither: 'auto',
      VideoPictureOption.gamut: 'perceptual',
    },
  );

  const VideoPicturePreset(this.label, this._windowsDescription,
      this._legacyDescription, this._settings);

  final String label;
  final String _windowsDescription;
  final String _legacyDescription;
  final PicturePresetSettings _settings;

  String description({required bool windows}) =>
      windows ? _windowsDescription : _legacyDescription;

  static List<VideoPictureOption> options({required bool windows}) => windows
      ? VideoPictureOption.values
          .where((option) => option != VideoPictureOption.tone)
          .toList()
      : const [
          VideoPictureOption.scale,
          VideoPictureOption.chroma,
          VideoPictureOption.deband,
        ];

  static VideoPicturePreset? match(PicturePresetSettings current,
      {required bool windows}) {
    for (final preset in values.skip(1)) {
      final target = preset.resolve(current, windows: windows);
      if (target.entries.every((entry) => current[entry.key] == entry.value)) {
        return preset;
      }
    }
    return null;
  }

  PicturePresetSettings resolve(PicturePresetSettings original,
      {required bool windows}) {
    if (this == VideoPicturePreset.original) {
      return {
        for (final option in options(windows: windows))
          option: original[option]!,
      };
    }
    if (windows) return _settings;
    return {
      for (final option in options(windows: false))
        option: this == balanced && option == VideoPictureOption.chroma
            ? 'bilinear'
            : _settings[option]!,
    };
  }
}

enum PicturePresetResult { applied, restored, recoveryUnconfirmed, interrupted }

/// Changes only the requested renderer options. A rejected write might have
/// reached mpv, so it is included in the rollback as well.
Future<PicturePresetResult> applyPicturePreset({
  required PicturePresetSettings previous,
  required PicturePresetSettings target,
  required Future<bool> Function(VideoPictureOption option, String value) write,
  required bool Function() isCurrent,
}) async {
  Future<bool> attempt(VideoPictureOption option, String value) async {
    try {
      return await write(option, value);
    } catch (_) {
      return false;
    }
  }

  final attempted = <({VideoPictureOption option, String previous})>[];
  for (final change in target.entries) {
    if (!isCurrent()) return PicturePresetResult.interrupted;
    final before = previous[change.key]!;
    if (before == change.value) continue;
    attempted.add((option: change.key, previous: before));
    if (await attempt(change.key, change.value)) continue;
    var restored = true;
    for (final entry in attempted.reversed) {
      if (!isCurrent()) return PicturePresetResult.interrupted;
      if (!await attempt(entry.option, entry.previous)) restored = false;
    }
    if (!isCurrent()) return PicturePresetResult.interrupted;
    return restored
        ? PicturePresetResult.restored
        : PicturePresetResult.recoveryUnconfirmed;
  }
  return isCurrent()
      ? PicturePresetResult.applied
      : PicturePresetResult.interrupted;
}

typedef PicturePresetSettings = ({String scale, String chroma, String deband});

enum VideoPicturePreset {
  original('默认（还原）', '恢复本次播放原来的三项设置', null),
  light('轻量', '双线性放大与色度重建，关闭去色带',
      (scale: 'bilinear', chroma: 'bilinear', deband: 'no')),
  balanced('均衡', 'Lanczos 放大、双线性色度重建，关闭去色带',
      (scale: 'lanczos', chroma: 'bilinear', deband: 'no')),
  detail('细节', 'EWA Lanczos 放大与色度重建，开启去色带',
      (scale: 'ewa_lanczos', chroma: 'ewa_lanczos', deband: 'yes'));

  const VideoPicturePreset(this.label, this.description, this.settings);

  final String label;
  final String description;
  final PicturePresetSettings? settings;

  PicturePresetSettings resolve(PicturePresetSettings original) =>
      settings ?? original;
}

enum PicturePresetResult { applied, restored, recoveryUnconfirmed, interrupted }

/// Changes only the requested renderer options. A rejected write might have
/// reached mpv, so it is included in the rollback as well.
Future<PicturePresetResult> applyPicturePreset({
  required PicturePresetSettings previous,
  required PicturePresetSettings target,
  required Future<bool> Function(String option, String value) write,
  required bool Function() isCurrent,
}) async {
  final changes = [
    (option: 'scale', previous: previous.scale, target: target.scale),
    (option: 'cscale', previous: previous.chroma, target: target.chroma),
    (option: 'deband', previous: previous.deband, target: target.deband),
  ];
  Future<bool> attempt(String option, String value) async {
    try {
      return await write(option, value);
    } catch (_) {
      return false;
    }
  }

  final attempted = <({String option, String previous})>[];
  for (final change in changes) {
    if (!isCurrent()) return PicturePresetResult.interrupted;
    if (change.previous == change.target) continue;
    attempted.add((option: change.option, previous: change.previous));
    if (await attempt(change.option, change.target)) continue;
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

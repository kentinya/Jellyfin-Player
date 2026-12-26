import 'video_debanding.dart';
import 'video_dithering.dart';

enum VideoPictureOption {
  scale('scale'),
  chroma('cscale', inheritsScale: true),
  deband('deband'),
  downscale('dscale', inheritsScale: true),
  dither('dither-depth'),
  tone('tone-mapping'),
  gamut('gamut-mapping-mode');

  const VideoPictureOption(this.mpvName, {this.inheritsScale = false});

  final String mpvName;
  final bool inheritsScale;
  String get property => 'options/$mpvName';

  String? normalize(String raw, {String? optionType}) {
    final value = raw.trim();
    if (value.isEmpty) {
      // media_kit also returns an empty string for an unavailable property.
      return inheritsScale && optionType?.trim().toLowerCase() == 'choice'
          ? ''
          : null;
    }
    if (const {'unknown', 'unavailable', '(null)', 'n/a'}
        .contains(value.toLowerCase())) {
      return null;
    }
    return switch (this) {
      deband => VideoDebanding.fromEngine(value)?.mpvValue,
      dither => VideoDithering.normalize(value),
      _ => value,
    };
  }
}

/// Shared read/choose/apply/verify flow for a single rendering option.
/// The caller supplies side-panel UI and an entry-generation guard so a stale
/// dialog cannot change a different video.
Future<void> chooseVideoPictureOption<T, V>({
  required bool Function() isCurrent,
  required Future<V?> Function() read,
  required V? original,
  required Future<T?> Function(V? original, V? current) choose,
  required V Function(T choice, V original) resolve,
  required void Function(V original) rememberOriginal,
  required Future<void> Function(V requested) write,
  required void Function(T choice) onApplied,
  required void Function() onFailure,
  bool announceUnchanged = false,
}) async {
  final before = await read();
  if (!isCurrent()) return;
  final baseline = original ?? before;
  final choice = await choose(baseline, before);
  if (!isCurrent() || choice == null || baseline == null || before == null) {
    return;
  }
  final target = resolve(choice, baseline);
  if (target == before && !announceUnchanged) return;
  // Preserve the original value even when write succeeds but verification fails.
  rememberOriginal(baseline);
  try {
    if (target != before) {
      await write(target);
      if (!isCurrent()) return;
      if (await read() != target) {
        throw StateError('Picture option not confirmed');
      }
    }
    if (isCurrent()) onApplied(choice);
  } catch (_) {
    if (isCurrent()) onFailure();
  }
}

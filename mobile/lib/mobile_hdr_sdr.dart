import 'mobile_hdr_format.dart';

/// App-local libmpv rendering settings, scoped to a single video Player.
/// An SDR target does not alter source delivery or the Jellyfin session.
class MobileHdrSdrSession {
  MobileHdrSdrSession({required this.read, required this.write});

  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final _saved = <String, String>{};

  static const settings = {
    'options/hwdec': 'mediacodec-copy',
    'options/target-prim': 'bt.709',
    'options/target-trc': 'srgb',
    'options/target-peak': '100',
    // Use the same SDR highlight roll-off for PQ and HLG.
    'options/tone-mapping': 'reinhard',
  };

  Future<bool> prepare({
    required bool Function() current,
    bool manualSoftware = false,
    bool hardwareOnly = false,
  }) async {
    try {
      final chosen = {
        ...settings,
        if (manualSoftware) 'options/hwdec': 'no',
        if (hardwareOnly) 'options/hwdec-software-fallback': 'no',
      };
      for (final setting in chosen.entries) {
        if (!current()) return false;
        final before = (await read(setting.key)).trim();
        if (before.isEmpty || !current()) return false;
        _saved[setting.key] = before;
        await write(setting.key, setting.value);
        final actual = (await read(setting.key)).trim().toLowerCase();
        if (setting.key == 'options/target-peak'
            ? double.tryParse(actual) != 100
            : actual != setting.value) {
          return false;
        }
      }
      return current();
    } catch (_) {
      return false;
    }
  }

  static bool matches(String key, String value) {
    final trimmed = value.trim().toLowerCase();
    return key == 'options/target-peak'
        ? double.tryParse(trimmed) == 100
        : trimmed == settings[key];
  }

  /// Legacy vo=gpu may not expose video-target-params. In that case the
  /// confirmed render settings and decoded PQ/HLG pixels establish the local
  /// path, not physical screen output. Any contradictory readback rejects it.
  static bool validFrame({
    required MobileHdrFormat base,
    required String renderer,
    required String gamma,
    required String pixelFormat,
    required String activeDecoder,
    required bool softAllowed,
    bool requireSoftware = false,
    String? targetGamma,
    String? targetPrimaries,
  }) {
    String norm(String? value) => (value ?? '').trim().toLowerCase();
    final expected = base == MobileHdrFormat.hlg
        ? const {'hlg', 'arib-std-b67'}
        : const {'pq', 'st2084', 'smpte2084'};
    final transfer = norm(targetGamma), primaries = norm(targetPrimaries);
    return (base == MobileHdrFormat.hdr10 || base == MobileHdrFormat.hlg) &&
        norm(renderer) == 'gpu' &&
        expected.contains(norm(gamma)) &&
        RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
            .hasMatch(norm(pixelFormat)) &&
        (requireSoftware
            ? const {'', 'no'}.contains(norm(activeDecoder))
            : (norm(activeDecoder) == 'mediacodec-copy' ||
                (softAllowed && norm(activeDecoder) == 'no'))) &&
        (const {'', 'srgb', 'gamma2.2'}.contains(transfer)) &&
        (const {'', 'bt.709', 'bt709'}.contains(primaries));
  }

  Future<bool> restore() async {
    var succeeded = true;
    for (final setting in _saved.entries.toList().reversed) {
      try {
        await write(setting.key, setting.value);
        if ((await read(setting.key)).trim() != setting.value) {
          succeeded = false;
        }
      } catch (_) {
        succeeded = false;
      }
    }
    _saved.clear();
    return succeeded;
  }
}

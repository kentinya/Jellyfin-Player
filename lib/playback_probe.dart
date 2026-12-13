/// Formatting for runtime properties. Missing readings are never substituted
/// with selected options, original codec metadata or a guessed output format.
class PlaybackProbe {
  const PlaybackProbe(this.values);

  final Map<String, String> values;

  String? read(String key) {
    final value = values[key]?.trim();
    if (value == null ||
        value.isEmpty ||
        const {'unknown', 'unavailable', '(null)', 'n/a'}
            .contains(value.toLowerCase())) {
      return null;
    }
    return value;
  }

  String? number(String key, String unit,
      {double scale = 1, int decimals = 1}) {
    final value = double.tryParse(read(key) ?? '');
    if (value == null || !value.isFinite || value < 0) return null;
    return '${(value / scale).toStringAsFixed(decimals)} $unit';
  }

  String? get renderTransfer =>
      switch (read('video-target-params/gamma')?.toLowerCase()) {
        'pq' || 'st2084' => 'PQ (ST 2084)',
        'hlg' => 'HLG',
        'srgb' => 'sRGB',
        'auto' => null,
        final value => value,
      };

  String? get cacheThroughput => number('cache-speed', 'Mbps', scale: 125000);

  String? get audioOutputFormat {
    final format = read('audio-out-params/format');
    final channels = read('audio-out-params/hr-channels');
    if (format == null && channels == null) return null;
    return [if (format != null) format, if (channels != null) channels]
        .join(' · ');
  }

  static String? displayHeadroom(double? value) {
    if (value == null || !value.isFinite || value <= 1) return null;
    return '${value.toStringAsFixed(2)}× SDR 白点';
  }
}

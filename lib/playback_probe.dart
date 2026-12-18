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

  bool? get isNetworkDemuxer => switch (read('demuxer-via-network')) {
        'yes' || 'true' => true,
        'no' || 'false' => false,
        _ => null,
      };

  /// mpv's measured main demuxer read speed, not the content bitrate.
  String? get networkCacheThroughput =>
      isNetworkDemuxer == true ? cacheThroughput : null;

  // mpv audio/format.c names the formats written to the audio API.
  // Neither a source codec nor the configured passthrough options prove output.
  static const _pcmFormats = {
    'u8',
    's16',
    's32',
    's64',
    'float',
    'double',
    'u8p',
    's16p',
    's32p',
    's64p',
    'floatp',
    'doublep',
  };

  static const _bitstreamFormats = {
    'spdif-aac': 'AAC',
    'spdif-ac3': 'Dolby Digital',
    'spdif-eac3': 'Dolby Digital Plus',
    'spdif-dts': 'DTS',
    'spdif-dtshd': 'DTS-HD',
    'spdif-mp3': 'MP3',
    'spdif-truehd': 'Dolby TrueHD',
  };

  String? get _audioFormat => read('audio-out-params/format')?.toLowerCase();

  String? get audioPassthroughCodec => _bitstreamFormats[_audioFormat];

  String? get audioOutputMode {
    if (read('current-ao')?.toLowerCase() == 'null') return '空输出（无设备）';
    final bitstream = audioPassthroughCodec;
    if (bitstream != null) return '码流直通 · $bitstream';
    if (_pcmFormats.contains(_audioFormat)) return 'PCM';
    return null;
  }

  String? get audioOutputFormat {
    final format = read('audio-out-params/format');
    final channels = read('audio-out-params/hr-channels');
    // IEC 61937 carrier channels are not the movie's speaker layout.
    if (audioPassthroughCodec != null) return format;
    if (format == null && channels == null) return null;
    return [if (format != null) format, if (channels != null) channels]
        .join(' · ');
  }

  static String? displayHeadroom(double? value) {
    if (value == null || !value.isFinite || value <= 1) return null;
    return '${value.toStringAsFixed(2)}× SDR 白点';
  }
}

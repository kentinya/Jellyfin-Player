import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';

class AndroidAudioOutputs {
  const AndroidAudioOutputs._(this.devices);
  final List<({String type, List<String> encodings})> devices;
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );
  static const _types = {
    'speaker': '本机扬声器',
    'earpiece': '听筒',
    'headphones': '有线耳机',
    'line': '线路输出',
    'bluetooth': '蓝牙',
    'usb': 'USB 音频',
    'hdmi': 'HDMI',
    'arc': 'HDMI ARC',
    'earc': 'HDMI eARC',
    'other': '其他输出',
  };
  static const _encodings = {
    'ac3': 'Dolby Digital',
    'eac3': 'Dolby Digital Plus',
    'eac3-joc': 'E-AC-3 JOC',
    'ac4': 'AC-4',
    'truehd': 'Dolby TrueHD',
    'dts': 'DTS',
    'dtshd': 'DTS-HD',
  };

  static AndroidAudioOutputs? parse(Object? value) {
    if (value is! List) return null;
    final devices = <({String type, List<String> encodings})>[];
    final seen = <String>{};
    for (final item in value.take(32)) {
      if (item is! Map) continue;
      final type = _types[item['type']];
      if (type == null) continue;
      final raw = item['encodings'];
      final encodings = raw is List
          ? _encodings.entries
              .where((entry) => raw.contains(entry.key))
              .map((entry) => entry.value)
              .toList()
          : const <String>[];
      if (seen.add('$type/${encodings.join('/')}')) {
        devices.add((type: type, encodings: encodings));
      }
    }
    if (devices.isEmpty && value.isNotEmpty) return null;
    return AndroidAudioOutputs._(devices);
  }

  static Future<AndroidAudioOutputs?> read() async {
    try {
      return parse(await _channel
          .invokeMethod<Object?>('audioOutputsSnapshot')
          .timeout(const Duration(milliseconds: 450)));
    } catch (_) {
      return null;
    }
  }

  String get connected => devices.isEmpty
      ? '系统未列出输出'
      : devices.map((device) => device.type).toSet().join('、');

  String get compressed {
    final reported = devices.where((device) => device.encodings.isNotEmpty);
    return reported.isEmpty
        ? '未报告'
        : reported.map((device) {
            return '${device.type}：${device.encodings.join('、')}';
          }).join('\n');
  }
}

class MobileAudioDiagnostics {
  const MobileAudioDiagnostics(
    this.probe, {
    this.outputs,
    this.currentTrackCodec,
    this.originalTrackCodecs = const [],
  });
  final PlaybackProbe probe;
  final AndroidAudioOutputs? outputs;
  final String? currentTrackCodec;
  final Iterable<String?> originalTrackCodecs;
  static const unknown = '未报告';

  static const properties = [
    'current-tracks/audio/codec',
    'current-ao',
    'audio-out-params/format',
    'audio-out-params/hr-channels',
    'audio-out-params/channels',
    'audio-out-params/samplerate',
  ];

  static Future<MobileAudioDiagnostics> read({
    required Future<String?> Function(String) property,
    String? currentTrackCodec,
    Iterable<String?> originalTrackCodecs = const [],
    Future<AndroidAudioOutputs?> Function() readOutputs =
        AndroidAudioOutputs.read,
  }) async {
    final (devices, entries) = await (
      readOutputs(),
      Future.wait(properties
          .map((key) async => MapEntry(key, await property(key) ?? ''))),
    ).wait;
    return MobileAudioDiagnostics(
      PlaybackProbe(Map.fromEntries(entries)),
      outputs: devices,
      currentTrackCodec: currentTrackCodec,
      originalTrackCodecs: originalTrackCodecs,
    );
  }

  static String? _codec(String? candidate) {
    final value = candidate?.trim();
    if (value == null || !RegExp(r'^[a-zA-Z0-9._+-]{1,28}$').hasMatch(value)) {
      return null;
    }
    if (const {'none', 'unknown', 'auto', 'no'}.contains(value.toLowerCase())) {
      return null;
    }
    return switch (value.toLowerCase()) {
      'ac3' => 'Dolby Digital',
      'eac3' => 'Dolby Digital Plus',
      'truehd' => 'Dolby TrueHD',
      _ => value.toUpperCase(),
    };
  }

  String get codec =>
      _codec(probe.read('current-tracks/audio/codec')) ??
      _codec(currentTrackCodec) ??
      unknown;

  Map<String, String> get rows {
    final original =
        originalTrackCodecs.map(_codec).whereType<String>().toSet();
    final ao = probe.read('current-ao')?.toLowerCase();
    final mode = probe.audioOutputMode;
    final isPcm = mode == 'PCM';
    final bitstream = ao == 'null' ? null : probe.audioPassthroughCodec;
    final rate = int.tryParse(probe.read('audio-out-params/samplerate') ?? '');
    return {
      '当前送入的音轨编码': codec,
      if (original.isNotEmpty) '原片可选音轨（Jellyfin）': original.take(8).join('、'),
      '播放器音频输出（mpv）': bitstream == null ? mode ?? '未确认' : '封装码流 · $bitstream',
      if (ao != null) '音频输出后端': ao,
      if (isPcm) 'PCM 样本格式': probe.read('audio-out-params/format') ?? unknown,
      if (isPcm)
        'PCM 输出声道': probe.read('audio-out-params/hr-channels') ??
            probe.read('audio-out-params/channels') ??
            unknown,
      if ((isPcm || bitstream != null) &&
          rate != null &&
          rate > 0 &&
          rate <= 768000)
        (isPcm ? 'PCM 输出采样率' : '码流载波采样率'): '$rate Hz',
      '实际输出设备': '未确认（未取得当前音频路由）',
      '安卓已连接输出': outputs?.connected ?? unknown,
      '设备声明的压缩格式': outputs?.compressed ?? unknown,
      '接收端解码': '未确认；Atmos / DTS:X 以接收设备显示为准。',
    };
  }
}

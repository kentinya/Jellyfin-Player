import 'playback_preferences.dart';
import 'playback_probe.dart';
import 'video_delivery.dart';

// Fixed schema: no media names, paths, server data, endpoint names or IDs.
abstract final class VideoAudioDiagnostic {
  static const properties = [
    'current-tracks/audio/codec',
    'current-ao',
    'audio-device',
    'audio-exclusive',
    'audio-spdif',
    'audio-out-params/format',
    'audio-out-params/channel-count',
    'audio-out-params/samplerate',
  ];

  static String format(PlaybackProbe probe, {VideoDelivery? negotiated}) {
    const unknown = '未确认';
    final codec = probe.read('current-tracks/audio/codec')?.toLowerCase();
    final backend = probe.read('current-ao')?.toLowerCase();
    final mode = probe.audioOutputMode;
    final pcm = mode == 'PCM';
    final bitstream = mode != null && mode.startsWith('码流直通');
    final device = probe.read('audio-device');
    final exclusive = probe.read('audio-exclusive')?.toLowerCase();
    final spdif = probe.values['audio-spdif']?.trim();
    final rate = int.tryParse(probe.read('audio-out-params/samplerate') ?? '');
    final channels =
        int.tryParse(probe.read('audio-out-params/channel-count') ?? '');
    final sampleFormat = probe.read('audio-out-params/format')?.toLowerCase();
    return [
      'Jellyfin Player · 音频输出诊断',
      '协商路径（非实时会话）：${negotiated?.label ?? unknown}',
      '当前音轨编码：${const {
        'aac',
        'ac3',
        'eac3',
        'truehd',
        'dts',
        'flac',
        'opus',
        'mp3',
        'pcm_s16le',
        'pcm_s24le',
        'pcm_s32le',
      }.contains(codec) ? codec!.toUpperCase() : unknown}',
      'Windows 独占设置：${switch (exclusive) {
        'yes' => '请求独占（系统是否授予未验证）',
        'no' => '未请求 PCM 独占',
        _ => unknown,
      }}',
      'HDMI 直通设置：${switch (spdif) {
        null => unknown,
        '' => '空列表或未读到',
        String value when VideoHdmiPassthrough.confirmed(value) => '已启用',
        _ => unknown,
      }}',
      '指定音频设备：${device == null ? unknown : device == 'auto' ? '系统默认' : '手动指定'}',
      '音频输出后端：${const {
        'wasapi',
        'dsound',
        'sdl',
        'null'
      }.contains(backend) ? backend : unknown}',
      '播放器音频输出：${mode ?? unknown}',
      if (pcm) 'PCM 样本格式：$sampleFormat',
      if (pcm)
        'PCM 输出声道数：${channels != null && channels > 0 && channels <= 64 ? channels : unknown}',
      if (pcm || bitstream)
        '${bitstream ? '直通载波' : 'PCM 输出'}采样率：${rate != null && rate > 0 && rate <= 10000000 ? '$rate Hz' : unknown}',
      '接收端解码：未验证；Atmos / DTS:X 以功放或回音壁的输入信息为准。',
    ].join('\n');
  }
}

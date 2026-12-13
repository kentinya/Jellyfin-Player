import 'package:flutter_test/flutter_test.dart';

import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/video_audio_diagnostic.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

void main() {
  test('reports real PCM and does not confuse requested and actual output', () {
    final report = VideoAudioDiagnostic.format(
      const PlaybackProbe({
        'current-tracks/audio/codec': 'aac',
        'current-ao': 'wasapi',
        'audio-device': 'auto',
        'audio-exclusive': 'yes',
        'audio-spdif': 'dts-hd,ac3,truehd,eac3',
        'audio-out-params/format': 'float',
        'audio-out-params/channel-count': '6',
        'audio-out-params/samplerate': '48000',
      }),
      negotiated: VideoDelivery.directPlay,
    );
    expect(report, contains('协商路径（非实时会话）：原画直放'));
    expect(report, contains('当前音轨编码：AAC'));
    expect(report, contains('指定音频设备：系统默认'));
    expect(report, contains('请求独占（系统是否授予未验证）'));
    expect(report, contains('HDMI 直通设置：已启用'));
    expect(report, contains('播放器音频输出：PCM'));
    expect(report, contains('PCM 输出声道数：6'));
    expect(report, contains('PCM 输出采样率：48000 Hz'));
  });

  test('does not report bitstream carrier count as speaker layout', () {
    final report = VideoAudioDiagnostic.format(const PlaybackProbe({
      'audio-out-params/format': 'spdif-truehd',
      'audio-out-params/channel-count': '8',
      'audio-out-params/samplerate': '192000',
    }));
    expect(report, contains('码流直通 · Dolby TrueHD'));
    expect(report, contains('直通载波采样率：192000 Hz'));
    expect(report, isNot(contains('声道数')));
    expect(report, contains('接收端解码：未验证'));
    expect(report, contains('HDMI 直通设置：未确认'));
  });

  test(
      'omits private raw values and unknown formats, preserving ambiguous empty option',
      () {
    final report = VideoAudioDiagnostic.format(const PlaybackProbe({
      'current-tracks/audio/codec': 'private-codec',
      'audio-out-params/format': 'private-format',
      'current-ao': 'private-backend',
      'audio-device': 'wasapi/private-endpoint-id',
      'path': 'https://private.example/video?token=secret',
      'audio-spdif': '',
      'audio-exclusive': 'no',
    }));
    expect(report, isNot(contains('private')));
    expect(report, isNot(contains('secret')));
    expect(report, contains('指定音频设备：手动指定'));
    expect(report, contains('HDMI 直通设置：空列表或未读到'));
    expect(report, contains('播放器音频输出：未确认'));
  });
}

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_audio_diagnostics.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'TrueHD metadata, current AAC, decoded PCM and HDMI reports stay separate',
      () {
    final devices = AndroidAudioOutputs.parse([
      {
        'type': 'hdmi',
        'encodings': ['truehd', 'eac3-joc']
      },
      {'type': 'speaker', 'encodings': []},
    ]);
    final data = MobileAudioDiagnostics(
      const PlaybackProbe({
        'current-tracks/audio/codec': 'aac',
        'current-ao': 'opensles',
        'audio-out-params/format': 's16',
        'audio-out-params/hr-channels': 'stereo',
        'audio-out-params/samplerate': '48000',
      }),
      outputs: devices,
      originalTrackCodecs: ['truehd', 'ac3', 'TRUEHD'],
    ).rows;
    expect(data['原片可选音轨（Jellyfin）'], 'Dolby TrueHD、Dolby Digital');
    expect(data['当前送入的音轨编码'], 'AAC');
    expect(data['播放器音频输出（mpv）'], 'PCM');
    expect(data['PCM 输出声道'], 'stereo');
    expect(data['PCM 输出采样率'], '48000 Hz');
    expect(data['安卓已连接输出'], 'HDMI、本机扬声器');
    expect(data['设备声明的压缩格式'], 'HDMI：E-AC-3 JOC、Dolby TrueHD');
    expect(data['实际输出设备'], startsWith('未确认'));
    expect(data['接收端解码'], startsWith('未确认'));
  });

  test('only readback proves a bitstream; carrier is not a PCM channel layout',
      () {
    const readback = MobileAudioDiagnostics(PlaybackProbe({
      'current-ao': 'audiotrack',
      'audio-out-params/format': 'spdif-eac3',
      'audio-out-params/channels': 'stereo',
      'audio-out-params/samplerate': '192000',
    }));
    expect(readback.rows['播放器音频输出（mpv）'], '封装码流 · Dolby Digital Plus');
    expect(readback.rows['码流载波采样率'], '192000 Hz');
    expect(readback.rows, isNot(contains('PCM 输出声道')));
    expect(readback.rows['实际输出设备'], startsWith('未确认'));
  });

  test('no runtime audio format and null backend are distinguished', () {
    const unknown = MobileAudioDiagnostics(
      PlaybackProbe({}),
      currentTrackCodec: 'eac3',
    );
    expect(unknown.rows['播放器音频输出（mpv）'], '未确认');
    expect(unknown.codec, 'Dolby Digital Plus');
    const empty = MobileAudioDiagnostics(PlaybackProbe({
      'current-ao': 'null',
      'audio-out-params/format': 'spdif-truehd',
    }));
    expect(empty.rows['播放器音频输出（mpv）'], '空输出（无设备）');
    expect(empty.rows, isNot(contains('码流载波采样率')));
  });

  test('device data is bounded and does not display names and IDs', () {
    final devices = AndroidAudioOutputs.parse([
      {'type': 'bluetooth', 'name': 'Alice headphones', 'id': 42},
      {'type': 'bluetooth', 'encodings': []},
      {
        'type': 'earc',
        'encodings': ['dtshd', 'unvetted']
      },
      {
        'type': 'usb',
        'encodings': ['ac3']
      },
      {
        'type': 'foreign value',
        'encodings': ['ac3']
      },
    ])!;
    expect(devices.connected, '蓝牙、HDMI eARC、USB 音频');
    expect(devices.compressed, 'HDMI eARC：DTS-HD\nUSB 音频：Dolby Digital');
    expect(AndroidAudioOutputs.parse([])?.connected, '系统未列出输出');
    expect(
        AndroidAudioOutputs.parse([
          {'type': '??'}
        ]),
        isNull);
  });

  test('bridge read captures devices and engine properties independently',
      () async {
    const channel =
        MethodChannel('app.jellyfincinema/android_video_capabilities');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'audioOutputsSnapshot');
      expect(call.arguments, isNull);
      return [
        {
          'type': 'arc',
          'encodings': ['ac3']
        },
        {'type': 'headphones', 'encodings': []},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final audio = await MobileAudioDiagnostics.read(property: (key) async {
      if (key == 'current-ao') return 'opensles';
      if (key == 'audio-out-params/format') return 'floatp';
      return null;
    });
    expect(audio.rows['播放器音频输出（mpv）'], 'PCM');
    expect(audio.rows['安卓已连接输出'], 'HDMI ARC、有线耳机');
    expect(audio.rows['设备声明的压缩格式'], 'HDMI ARC：Dolby Digital');
    expect(audio.rows['实际输出设备'], startsWith('未确认'));
  });
}

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

enum MobileAudioOutput {
  pcm('解码为 PCM'),
  hdmi('HDMI 直通优先');

  const MobileAudioOutput(this.label);
  final String label;
}

class MobileHdmiProbe {
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );

  static Future<bool> eligible(String codec, int rate, int channels) async {
    try {
      return await _channel.invokeMethod<bool>('hdmiBitstreamEligible', {
            'codec': codec,
            'rate': rate,
            'channels': channels,
          }).timeout(const Duration(milliseconds: 450)) ==
          true;
    } catch (_) {
      return false;
    }
  }
}

String? mpvBitstreamCodec(AudioTrack track) => switch (track.codec) {
      'ac3' || 'ac-3' => 'ac3',
      'eac3' || 'e-ac-3' => 'eac3',
      'dts' => 'dts',
      'dtshd' || 'dts-hd' => 'dts-hd',
      'truehd' => 'truehd',
      _ => null,
    };

/// Use only the backend already chosen by the active player; never switch
/// OpenSL ES to another audio backend just to advertise a feature.
class MobileMpvDirectAudio {
  MobileMpvDirectAudio({
    required this.read,
    required this.write,
    this.eligible = MobileHdmiProbe.eligible,
  });

  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final Future<bool> Function(String, int, int) eligible;
  static const _setting = 'options/audio-spdif';
  String? _requested;
  int _revision = 0;
  bool _closed = false;
  Future<void> _tail = Future<void>.value();

  Future<void> clear() => _update(() async => '');

  Future<void> refresh(AudioTrack track,
      {required bool atNormalRate, required bool Function() current}) {
    return _update(() async {
      final codec = mpvBitstreamCodec(track);
      final rate = track.samplerate ?? 0;
      final channels = track.channelscount ?? 0;
      if (!current() ||
          !atNormalRate ||
          codec == null ||
          rate < 8000 ||
          rate > 192000 ||
          !const {1, 2, 6, 8}.contains(channels)) {
        return '';
      }
      final backend = (await read('current-ao')).trim().toLowerCase();
      if (backend != 'audiotrack' || !current()) return '';
      return await eligible(codec, rate, channels) && current() ? codec : '';
    });
  }

  Future<void> _update(Future<String> Function() choose) {
    final revision = ++_revision;
    Future<void> run() async {
      if (_closed || revision != _revision) return;
      var codec = '';
      try {
        codec = await choose();
      } catch (_) {
        // A missing/unverified device or build stays on decoded PCM.
      }
      if (_closed || revision != _revision || codec == _requested) return;
      try {
        await write(_setting, codec);
        _requested = codec;
      } catch (_) {
        if (codec.isNotEmpty) {
          try {
            await write(_setting, '');
            _requested = '';
          } catch (_) {}
        }
      }
    }

    return _tail = _tail.then((_) => run());
  }

  void close() {
    _closed = true;
    ++_revision;
  }
}

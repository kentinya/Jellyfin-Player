import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_advanced_audio.dart';
import 'package:media_kit/media_kit.dart';

const track = AudioTrack('2', null, 'en',
    codec: 'truehd', samplerate: 48000, channelscount: 8);

void main() {
  test('PCM default and unsupported backend never ask for bitstream', () async {
    final writes = <String>[];
    var probes = 0;
    final output = MobileMpvDirectAudio(
      read: (_) async => 'opensles',
      write: (setting, value) async => writes.add(value),
      eligible: (codec, rate, count) async {
        probes++;
        return true;
      },
    );
    await output.clear();
    await output.refresh(track, atNormalRate: true, current: () => true);
    expect(writes, ['']);
    expect(probes, 0);
    output.close();
  });

  test('only requested format gets enabled and HDMI loss returns to PCM',
      () async {
    final writes = <String>[];
    var direct = true;
    final output = MobileMpvDirectAudio(
      read: (_) async => 'audiotrack',
      write: (setting, value) async => writes.add(value),
      eligible: (codec, rate, count) async {
        expect((codec, rate, count), ('truehd', 48000, 8));
        return direct;
      },
    );
    await output.refresh(track, atNormalRate: true, current: () => true);
    expect(writes, ['truehd']);
    direct = false;
    await output.refresh(track, atNormalRate: true, current: () => true);
    expect(writes, ['truehd', '']);
    await output.refresh(track, atNormalRate: false, current: () => true);
    expect(writes, ['truehd', '']);
    output.close();
  });

  test('late HDMI capability cannot override a newer PCM choice', () async {
    final writes = <String>[];
    final began = Completer<void>();
    final reply = Completer<bool>();
    final output = MobileMpvDirectAudio(
      read: (_) async => 'audiotrack',
      write: (setting, value) async => writes.add(value),
      eligible: (_, __, ___) {
        began.complete();
        return reply.future;
      },
    );
    final pending =
        output.refresh(track, atNormalRate: true, current: () => true);
    await began.future;
    final cleared = output.clear();
    reply.complete(true);
    await Future.wait([pending, cleared]);
    expect(writes, ['']);
    output.close();
  });
}

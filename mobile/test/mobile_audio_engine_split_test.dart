import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_device_audio.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel =
      MethodChannel('app.jellyfincinema/android_video_capabilities');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Media3 and libmpv do not share codec inventories', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'media3AudioInventory');
      return <String>['truehd', 'eac3'];
    });
    final media3 = await MobileAudioCapabilities.probeMedia3();
    final mpv = MobileAudioCapabilities.fromMpvDecoderList(
        '[{"codec":"alac"},{"codec":"flac"}]');
    expect(media3.media3, isTrue);
    expect(media3.codecs, {'aac', 'truehd', 'eac3'});
    expect(mpv.media3, isFalse);
    expect(mpv.codecs, {'aac', 'alac', 'flac'});
  });

  test('checks the actual selected track characteristics on Media3', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'media3AudioTrackSupport');
      expect(call.arguments, {'codec': 'truehd', 'sampleRate': 48000, 'channels': 8});
      return 'ffmpeg';
    });
    final media3 = MobileAudioCapabilities.fromDecoders({'truehd'}, media3: true);
    final mpv = MobileAudioCapabilities.fromDecoders({'aac'});
    const track = MediaTrackInfo(type: 'Audio', codec: 'truehd',
        sampleRate: 48000, channelCount: 8);
    expect(await media3.supportsTrack(track, 'mkv'), isTrue);
    expect(await mpv.supportsTrack(track, 'mkv'), isFalse);
  });

  test('the explicitly selected source track supersedes its default', () {
    const plan = PlaybackPlan(
      item: JellyfinItem(id: 'm', name: 'Movie', type: 'Movie'),
      mediaSourceId: 'e',
      defaultAudioStreamIndex: 1,
      serverAudioStreamIndex: 2,
      tracks: [
        MediaTrackInfo(type: 'Audio', index: 1, codec: 'truehd'),
        MediaTrackInfo(type: 'Audio', index: 2, codec: 'aac'),
      ],
    );
    expect(const MobileAudioCapabilities.baseline().selectedCodec(plan), 'aac');
  });
}

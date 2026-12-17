import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('latest desktop playback settings survive a restart', () async {
    FlutterSecureStorage.setMockInitialValues({'jf_token': 'keep-me'});
    final settings = PlaybackPreferences()
      ..hardware = false
      ..mode = VideoPlaybackMode.originalOnly
      ..access = VideoAudioAccess.exclusive
      ..passthrough = true
      ..highBitrateCache = true
      ..multichannel = false;
    final first = settings.save();
    settings.mode = VideoPlaybackMode.smoothPreferred;
    await Future.wait([first, settings.save()]);

    final restarted = PlaybackPreferences();
    await restarted.load();
    expect(restarted.hardware, isFalse);
    expect(restarted.mode, VideoPlaybackMode.smoothPreferred);
    expect(restarted.access, VideoAudioAccess.exclusive);
    expect(restarted.passthrough, isTrue);
    expect(restarted.highBitrateCache, isTrue);
    expect(restarted.multichannel, isFalse);
    expect(await restarted.storage.read(key: 'jf_token'), 'keep-me');
  });

  test('invalid or unknown stored values fall back independently', () async {
    for (final serialized in [
      'not JSON',
      '{"mode":"future","hardware":"off","passthrough":true}',
    ]) {
      FlutterSecureStorage.setMockInitialValues({
        PlaybackPreferences.storageKey: serialized,
      });
      final settings = PlaybackPreferences();
      await settings.load();
      expect(settings.mode, VideoPlaybackMode.originalPreferred);
      expect(settings.hardware, isTrue);
      expect(settings.passthrough, serialized.startsWith('{'));
    }
  });
}

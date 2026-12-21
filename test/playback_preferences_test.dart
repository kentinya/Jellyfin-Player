import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('latest desktop playback settings survive a restart', () async {
    FlutterSecureStorage.setMockInitialValues({'jf_token': 'keep-me'});
    final settings = PlaybackPreferences()
      ..hardware = false
      ..access = VideoAudioAccess.exclusive
      ..passthrough = true
      ..cacheMiB = 256
      ..multichannel = false;
    final first = settings.save();
    settings.cacheMiB = 1024;
    await Future.wait([first, settings.save()]);

    final restarted = PlaybackPreferences();
    await restarted.load();
    expect(restarted.hardware, isFalse);
    expect(restarted.access, VideoAudioAccess.exclusive);
    expect(restarted.passthrough, isTrue);
    expect(restarted.cacheMiB, 1024);
    expect(restarted.multichannel, isFalse);
    expect(await restarted.storage.read(key: 'jf_token'), 'keep-me');
  });

  test('invalid or unknown stored values fall back independently', () async {
    for (final serialized in [
      'not JSON',
      '{"mode":"future","hardware":"off","passthrough":true,"videoCacheMiB":1025}',
    ]) {
      FlutterSecureStorage.setMockInitialValues({
        PlaybackPreferences.storageKey: serialized,
      });
      final settings = PlaybackPreferences();
      await settings.load();
      expect(settings.cacheMiB, isNull);
      expect(settings.hardware, isTrue);
      expect(settings.passthrough, serialized.startsWith('{'));
    }
  });

  test('the legacy high cache migrates to 192 MiB and can be reset', () async {
    FlutterSecureStorage.setMockInitialValues({
      PlaybackPreferences.storageKey:
          '{"mode":"smoothPreferred","highBitrateCache":true}',
    });
    final settings = PlaybackPreferences();
    await settings.load();
    expect(settings.cacheMiB, 192);
    settings.cacheMiB = null;
    await settings.save();

    final restarted = PlaybackPreferences();
    await restarted.load();
    expect(restarted.cacheMiB, isNull);
    expect(await restarted.storage.read(key: PlaybackPreferences.storageKey),
        isNot(contains('"mode"')));
  });
}

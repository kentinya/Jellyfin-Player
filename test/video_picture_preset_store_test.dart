import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_picture_preset.dart';
import 'package:jellyfin_universal_player/video_picture_preset_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no startup preset unless explicitly saved, including unknown values',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    expect(await const VideoPicturePresetStore().load(),
        VideoPicturePreset.original);
    FlutterSecureStorage.setMockInitialValues({
      VideoPicturePresetStore.key: 'unsupported-value',
    });
    expect(await const VideoPicturePresetStore().load(),
        VideoPicturePreset.original);
  });

  test('saved preset survives a new store and opt-out removes only its key',
      () async {
    const storage = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({'jf_token': 'test-token'});
    const store = VideoPicturePresetStore(storage: storage);
    for (final preset in [
      VideoPicturePreset.light,
      VideoPicturePreset.balanced,
      VideoPicturePreset.detail,
    ]) {
      await store.save(preset);
      final reloaded = VideoPicturePresetStore(storage: storage);
      expect(await reloaded.load(), preset);
    }
    await store.save(VideoPicturePreset.original);
    expect(await storage.read(key: VideoPicturePresetStore.key), isNull);
    expect(await storage.read(key: 'jf_token'), 'test-token');
  });
}

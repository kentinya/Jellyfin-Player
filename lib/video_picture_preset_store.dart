import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'video_picture_preset.dart';

/// Machine-local, opt-in startup preset. Independent of the Jellyfin account
/// and never written by the temporary picture controls.
class VideoPicturePresetStore {
  const VideoPicturePresetStore({
    this.storage = const FlutterSecureStorage(),
  });

  final FlutterSecureStorage storage;
  static const key = 'video_picture_startup_preset';

  Future<VideoPicturePreset> load() async {
    final value = await storage.read(key: key);
    return switch (value) {
      'light' => VideoPicturePreset.light,
      'balanced' => VideoPicturePreset.balanced,
      'detail' => VideoPicturePreset.detail,
      _ => VideoPicturePreset.original,
    };
  }

  Future<void> save(VideoPicturePreset preset) {
    if (preset == VideoPicturePreset.original) return storage.delete(key: key);
    return storage.write(key: key, value: preset.name);
  }
}

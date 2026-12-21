import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'video_buffer_profile.dart';

/// Machine-local settings, independent from the signed-in Jellyfin account.
class PlaybackPreferences {
  PlaybackPreferences({this.storage = const FlutterSecureStorage()});

  static final _local = PlaybackPreferences();
  static const storageKey = 'desktop_playback_preferences_v1';

  final FlutterSecureStorage storage;
  Future<void> _pending = Future<void>.value();
  bool hardware = true;
  bool multichannel = true;
  VideoAudioAccess access = VideoAudioAccess.shared;
  bool passthrough = false;
  int? cacheMiB;

  /// Load before creating a player; unreadable settings never prevent launch.
  static Future<void> restore() => _local.load();
  static Future<void> flush() => _local._pending;

  Future<void> load() async {
    try {
      final raw = await storage
          .read(key: storageKey)
          .timeout(const Duration(seconds: 2));
      if (raw == null) return;
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return;
      hardware = _bool(data['hardware'], hardware);
      multichannel = _bool(data['multichannel'], multichannel);
      access = _byName(VideoAudioAccess.values, data['access'], access);
      passthrough = _bool(data['passthrough'], passthrough);
      final cache = data['videoCacheMiB'];
      cacheMiB = data.containsKey('videoCacheMiB')
          ? (cache is int && VideoBufferProfile.isValid(cache) ? cache : null)
          : (data['highBitrateCache'] == true ? VideoBufferProfile.legacyMiB : null);
    } catch (_) {
      // Ignore unavailable secure storage and malformed older settings.
    }
  }

  /// Serialize writes so rapid changes cannot persist an older snapshot last.
  Future<void> save() {
    final raw = jsonEncode({
      'hardware': hardware,
      'multichannel': multichannel,
      'access': access.name,
      'passthrough': passthrough,
      'videoCacheMiB': cacheMiB,
    });
    return _pending = _pending.then((_) async {
      try {
        await storage.write(key: storageKey, value: raw);
      } catch (_) {
        // Keep the in-memory change if this machine cannot write settings.
      }
    });
  }

  static bool _bool(Object? value, bool fallback) =>
      value is bool ? value : fallback;
  static T _byName<T extends Enum>(List<T> values, Object? name, T fallback) =>
      values.where((value) => value.name == name).firstOrNull ?? fallback;

  static bool get hardwareAcceleration => _local.hardware;
  static set hardwareAcceleration(bool value) {
    if (_local.hardware == value) return;
    _local.hardware = value;
    _local.save();
  }

  static bool get multichannelAudio => _local.multichannel;
  static set multichannelAudio(bool value) {
    if (_local.multichannel == value) return;
    _local.multichannel = value;
    _local.save();
  }

  static VideoAudioAccess get videoAudioAccess => _local.access;
  static set videoAudioAccess(VideoAudioAccess value) {
    if (_local.access == value) return;
    _local.access = value;
    _local.save();
  }

  static bool get videoHdmiPassthrough => _local.passthrough;
  static set videoHdmiPassthrough(bool value) {
    if (_local.passthrough == value) return;
    _local.passthrough = value;
    _local.save();
  }

  static int? get videoCacheMiB => _local.cacheMiB;
  static set videoCacheMiB(int? value) {
    if (value != null && !VideoBufferProfile.isValid(value)) {
      throw RangeError.range(value, 1, VideoBufferProfile.maxMiB, 'videoCacheMiB');
    }
    if (_local.cacheMiB == value) return;
    _local.cacheMiB = value;
    _local.save();
  }
}

// A requested mode is not proof of the operating system's active share mode.
enum VideoAudioAccess {
  shared('共享（默认）'),
  exclusive('优先请求 WASAPI 独占');

  const VideoAudioAccess(this.label);
  final String label;

  bool shouldRequest({required bool windows, required bool isAudio}) =>
      this == exclusive && windows && !isAudio;
}

enum VideoAudioMenuAction { shared, exclusive, toggleHdmiPassthrough }

abstract final class VideoHdmiPassthrough {
  static const codecs = ['ac3', 'eac3', 'truehd', 'dts-hd'];

  static String? request({
    required bool enabled,
    required bool windows,
    required bool isAudio,
  }) =>
      enabled && windows && !isAudio ? codecs.join(',') : null;

  static bool confirmed(String value) {
    final reported = value.split(',').map((value) => value.trim()).toSet();
    return reported.length == codecs.length && reported.containsAll(codecs);
  }
}

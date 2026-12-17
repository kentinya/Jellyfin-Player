import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum VideoPlaybackMode {
  originalPreferred('原画优先', '优先直放，必要时转码'),
  originalOnly('强制原画', '只直放，不重封装或转码'),
  smoothPreferred('流畅优先', '按 12 Mbps 协商，可转码');

  const VideoPlaybackMode(this.label, this.description);

  final String label;
  final String description;

  bool get directPlayOnly => this == originalOnly;
  int? get maxStreamingBitrate => this == smoothPreferred ? 12000000 : null;
}

/// Machine-local settings, independent from the signed-in Jellyfin account.
class PlaybackPreferences {
  PlaybackPreferences({this.storage = const FlutterSecureStorage()});

  static final _local = PlaybackPreferences();
  static const storageKey = 'desktop_playback_preferences_v1';

  final FlutterSecureStorage storage;
  Future<void> _pending = Future<void>.value();
  VideoPlaybackMode mode = VideoPlaybackMode.originalPreferred;
  bool hardware = true;
  bool multichannel = true;
  VideoAudioAccess access = VideoAudioAccess.shared;
  bool passthrough = false;
  bool highBitrateCache = false;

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
      mode = _byName(VideoPlaybackMode.values, data['mode'], mode);
      hardware = _bool(data['hardware'], hardware);
      multichannel = _bool(data['multichannel'], multichannel);
      access = _byName(VideoAudioAccess.values, data['access'], access);
      passthrough = _bool(data['passthrough'], passthrough);
      highBitrateCache = _bool(data['highBitrateCache'], highBitrateCache);
    } catch (_) {
      // Ignore unavailable secure storage and malformed older settings.
    }
  }

  /// Serialize writes so rapid changes cannot persist an older snapshot last.
  Future<void> save() {
    final raw = jsonEncode({
      'mode': mode.name,
      'hardware': hardware,
      'multichannel': multichannel,
      'access': access.name,
      'passthrough': passthrough,
      'highBitrateCache': highBitrateCache,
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

  static VideoPlaybackMode get videoMode => _local.mode;
  static set videoMode(VideoPlaybackMode value) {
    if (_local.mode == value) return;
    _local.mode = value;
    _local.save();
  }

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

  static bool get highBitrateVideoCache => _local.highBitrateCache;
  static set highBitrateVideoCache(bool value) {
    if (_local.highBitrateCache == value) return;
    _local.highBitrateCache = value;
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

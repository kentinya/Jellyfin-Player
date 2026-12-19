import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_device_video.dart';

/// This is permission to try a small original locally, not a benchmark.
class MobileSoftwareVideo {
  const MobileSoftwareVideo.disabled() : codecs = const {};

  MobileSoftwareVideo.fromInventory(
    String raw, {
    required int cores,
    required int totalBytes,
    required bool lowRam,
  }) : codecs = cores < 4 || totalBytes < 3072 * 1024 * 1024 || lowRam
           ? const {}
           : _parse(raw);

  MobileSoftwareVideo._manual(this.codecs);

  bool acceptsManual(MediaTrackInfo track) => codecs.contains(codec(track));

  final Set<String> codecs;
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );
  static const _softwareNames = {
    'h264': {'h264'},
    'hevc': {'hevc'},
    'vp8': {'vp8', 'libvpx'},
    'vp9': {'vp9', 'libvpx-vp9'},
    'av1': {'av1', 'libdav1d', 'libaom-av1'},
    'mpeg2video': {'mpeg2video'},
    'mpeg4': {'mpeg4'},
  };

  static Set<String> _parse(String raw) {
    if (raw.isEmpty || raw.length > 1024 * 1024) return const {};
    try {
      final rows = jsonDecode(raw);
      if (rows is! List) return const {};
      return Set.unmodifiable({
        for (final entry in rows.whereType<Map>())
          if (_softwareNames[entry['codec']]?.contains(entry['driver']) == true)
            entry['codec'] as String,
      });
    } catch (_) {
      return const {};
    }
  }

  static Future<MobileSoftwareVideo> probe(
    Player player, {
    bool manual = false,
  }) async {
    final native = player.platform;
    if (native is! NativePlayer) return const MobileSoftwareVideo.disabled();
    try {
      if (manual) {
        return MobileSoftwareVideo._manual(
          _parse(
            await native
                .getProperty('decoder-list')
                .timeout(const Duration(milliseconds: 850)),
          ),
        );
      }
      final (info, list) = await (
        _channel
            .invokeMapMethod<String, Object?>('videoMemorySnapshot')
            .timeout(const Duration(milliseconds: 350)),
        native
            .getProperty('decoder-list')
            .timeout(const Duration(milliseconds: 650)),
      ).wait;
      return MobileSoftwareVideo.fromInventory(
        list,
        cores: info?['processors'] as int? ?? 0,
        totalBytes: info?['totalBytes'] as int? ?? 0,
        lowRam: info?['lowRam'] != false || info?['lowMemory'] != false,
      );
    } catch (_) {
      return const MobileSoftwareVideo.disabled();
    }
  }

  static Future<MobileSoftwareVideo> probeMedia3() async {
    try {
      final values = await _channel.invokeListMethod<String>('media3SoftwareVideoInventory')
          .timeout(const Duration(milliseconds: 900));
      return MobileSoftwareVideo._manual(
        Set.unmodifiable((values ?? const <String>[])
            .where(_softwareNames.containsKey)),
      );
    } catch (_) {
      return const MobileSoftwareVideo.disabled();
    }
  }

  static String? codec(MediaTrackInfo track) {
    if (track.type != 'Video') return null;
    final value = track.codec?.trim().toLowerCase();
    return switch (value) {
      'h265' || 'h.265' => 'hevc',
      'avc' || 'avc1' => 'h264',
      'vp08' => 'vp8',
      'vp09' => 'vp9',
      'av01' => 'av1',
      _ => value,
    };
  }

  static bool ordinarySdr(MediaTrackInfo track) {
    final range = (track.videoRangeType ?? track.videoRange)
        ?.trim()
        .toLowerCase();
    return range == 'sdr' &&
        !track.isHdr &&
        (track.rpuPresentFlag ?? 0) <= 0 &&
        (track.elPresentFlag ?? 0) <= 0 &&
        track.hdr10PlusPresentFlag != true;
  }

  Set<String> get hevcProfiles =>
      codecs.contains('hevc') ? const {'main', 'main 10'} : const {};
  Set<String> get extraModes => {
    if (codecs.contains('vp8')) 'vp8',
    if (codecs.contains('vp9')) ...['vp9-8', 'vp9-10'],
    if (codecs.contains('av1')) ...['av1-8', 'av1-10'],
  };
  Set<String> get legacy => codecs.intersection(const {'mpeg2video', 'mpeg4'});

  bool allows(MediaTrackInfo track) {
    final name = codec(track);
    if (!ordinarySdr(track) || !codecs.contains(name)) return false;
    final width = track.width, height = track.height, fps = track.frameRate;
    final maxPixels = name == 'av1' ? 1280 * 720 : 1920 * 1080;
    if (width == null ||
        height == null ||
        width <= 0 ||
        height <= 0 ||
        width > 1920 ||
        height > 1920 ||
        width * height > maxPixels ||
        fps == null ||
        !fps.isFinite ||
        fps <= 0 ||
        fps > 30.1 ||
        (track.bitRate ?? 0) > 16000000) {
      return false;
    }
    return switch (name) {
      'hevc' => hevcProfile(track) != null,
      'vp8' || 'vp9' || 'av1' => extraVideoMode(track) != null,
      'h264' => (track.bitDepth ?? 8) <= 10,
      _ => (track.bitDepth ?? 8) == 8,
    };
  }
}

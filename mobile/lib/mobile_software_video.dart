import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

/// Decoder inventory permits a local attempt; it does not predict performance.
class MobileSoftwareVideo {
  const MobileSoftwareVideo.disabled() : codecs = const {};

  MobileSoftwareVideo.fromInventory(
    String raw, {
    required int cores,
    required int totalBytes,
    required bool lowRam,
  }) : codecs = _parse(raw);

  MobileSoftwareVideo._manual(this.codecs);

  bool acceptsManual(MediaTrackInfo track) => codecs.contains(codec(track));

  /// Use both inventories when negotiating an original that can be retried
  /// on a second local software engine; this does not select that engine.
  MobileSoftwareVideo withFallback(MobileSoftwareVideo fallback) =>
      MobileSoftwareVideo._manual(Set.unmodifiable({...codecs, ...fallback.codecs}));

  final Set<String> codecs;
  static const mpvSoftwareFallbackCodecs = {
    'prores', 'vc1', 'wmv2', 'mpeg1video', 'theora', 'rv20',
  };
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );
  static const _softwareNames = {
    'h264': {'h264'},
    'hevc': {'hevc'},
    'vp8': {'vp8', 'libvpx'},
    'vp9': {'vp9', 'libvpx-vp9'},
    'av1': {'av1', 'libdav1d', 'libaom-av1'},
    'mpeg1video': {'mpeg1video'},
    'mpeg2video': {'mpeg2video'},
    'mpeg4': {'mpeg4'},
    'prores': {'prores'},
    'vc1': {'vc1'},
    'wmv2': {'wmv2'},
    'theora': {'theora'},
    'rv20': {'rv20'},
  };

  static bool hasDav1d(String raw) {
    if (raw.isEmpty || raw.length > 1024 * 1024) return false;
    try {
      final rows = jsonDecode(raw);
      return rows is List && rows.whereType<Map>().any((entry) =>
          entry['codec'] == 'av1' && entry['driver'] == 'libdav1d');
    } on FormatException {
      return false;
    }
  }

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
      final list = await native.getProperty('decoder-list')
          .timeout(const Duration(milliseconds: 850));
      return MobileSoftwareVideo._manual(_parse(list));
    } catch (_) {
      return const MobileSoftwareVideo.disabled();
    }
  }

  static Future<MobileSoftwareVideo> probeMedia3({bool systemOnly = false}) async {
    try {
      final values = await _channel.invokeListMethod<String>(
          'media3SoftwareVideoInventory', {'systemOnly': systemOnly})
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

  // Codec presence permits a local attempt; it does not predict performance.
  bool allows(MediaTrackInfo track) => acceptsManual(track);
}

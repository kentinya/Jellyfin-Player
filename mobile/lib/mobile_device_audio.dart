import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

/// Candidate codecs shared with desktop. Only those that this libmpv build
/// actually exposes are advertised (apart from the existing AAC baseline).
const _codecs = {
  'ac3',
  'eac3',
  'flac',
  'opus',
  'vorbis',
  'mp3',
  'alac',
  'truehd',
  'dts',
  'pcm_s16le',
  'pcm_s24le',
  'pcm_s32le',
};
const _webm = {'vorbis', 'opus'};
const _mp4 = {'aac', 'ac3', 'eac3', 'flac', 'mp3', 'alac'};
const _mov = {
  'aac',
  'ac3',
  'eac3',
  'mp3',
  'alac',
  'pcm_s16le',
  'pcm_s24le',
  'pcm_s32le'
};

String? canonicalMobileAudioCodec(String? codec) {
  final key = codec?.trim().toLowerCase();
  return switch (key) {
    'dca' || 'dtshd' || 'dts-hd' || 'dts-express' => 'dts',
    'mp4a' => 'aac',
    'ac-3' => 'ac3',
    'ec-3' || 'e-ac-3' || 'eac3-joc' => 'eac3',
    '' => null,
    _ => key,
  };
}

class MobileAudioCapabilities {
  const MobileAudioCapabilities.baseline({this.media3 = false})
      : codecs = const {'aac'};

  MobileAudioCapabilities.fromDecoders(Iterable<String> decoders,
      {this.media3 = false})
      : codecs = Set.unmodifiable({
          'aac',
          for (final name in decoders.map(canonicalMobileAudioCodec))
            if (_codecs.contains(name)) name!,
        });

  factory MobileAudioCapabilities.fromMpvDecoderList(String value) {
    // libmpv's string representation of a node property is JSON. Do not
    // guess support from names in free-form descriptions or hardware labels.
    if (value.isEmpty || value.length > 1024 * 1024) {
      return const MobileAudioCapabilities.baseline();
    }
    try {
      final list = jsonDecode(value);
      if (list is! List) return const MobileAudioCapabilities.baseline();
      return MobileAudioCapabilities.fromDecoders([
        for (final entry in list)
          if (entry is Map && entry['codec'] is String)
            entry['codec'] as String,
      ]);
    } on FormatException {
      return const MobileAudioCapabilities.baseline();
    }
  }

  final Set<String> codecs;
  final bool media3;

  static const _channel =
      MethodChannel('app.jellyfincinema/android_video_capabilities');

  static Future<MobileAudioCapabilities> probeMedia3() async {
    try {
      final inventory = await _channel
          .invokeListMethod<String>('media3AudioInventory')
          .timeout(const Duration(milliseconds: 900));
      if (inventory != null) {
        return MobileAudioCapabilities.fromDecoders(inventory, media3: true);
      }
    } catch (_) {
      // This probe must not return a libmpv capability list.
    }
    return const MobileAudioCapabilities.baseline(media3: true);
  }

  /// Null means the exact format was not judged (missing metadata or probe).
  Future<bool?> supportsTrack(MediaTrackInfo track, String? container) async {
    final name = canonicalMobileAudioCodec(track.codec);
    if (name == null) return null;
    if (!forContainer(container).contains(name)) return false;
    if (!media3) return true;
    try {
      final result = await _channel.invokeMethod<String>('media3AudioTrackSupport', {
        'codec': name,
        'sampleRate': track.sampleRate,
        'channels': track.channelCount,
      }).timeout(const Duration(milliseconds: 450));
      return result != null;
    } catch (_) {
      return null;
    }
  }

  // Only Media3 may use this inventory entry. The pinned libmpv can demux
  // TrueHD but does not compile its software decoder.
  static Future<bool> media3HasTrueHd() async {
    try {
      return await const MethodChannel(
              'app.jellyfincinema/android_video_capabilities')
          .invokeMethod<bool>('media3TrueHdDecoder')
          .timeout(const Duration(milliseconds: 900)) == true;
    } catch (_) {
      return false;
    }
  }

  static MobileAudioCapabilities? _known;

  static Future<MobileAudioCapabilities> probe(Player player) async {
    final cached = _known;
    if (cached != null) return cached;
    final native = player.platform;
    if (native is! NativePlayer) {
      return const MobileAudioCapabilities.baseline();
    }
    try {
      final list = await native
          .getProperty('decoder-list')
          .timeout(const Duration(milliseconds: 650));
      final caps = MobileAudioCapabilities.fromMpvDecoderList(list);
      // A transient failure must not permanently limit later opens.
      if (caps.codecs.length > 1) _known = caps;
      return caps;
    } catch (_) {
      return const MobileAudioCapabilities.baseline();
    }
  }

  Set<String> forContainer(String? container) =>
      switch (container?.split(',').first.trim().toLowerCase()) {
        'mp4' || 'm4v' => codecs.intersection(_mp4),
        'mov' => codecs.intersection(_mov),
        'webm' => codecs.intersection(_webm),
        _ => codecs,
      };

  String jellyfinCodecs(String container) {
    final names = forContainer(container);
    return [...names, if (names.contains('dts')) 'dca'].join(',');
  }

  /// Missing metadata is not evidence that the audio is unsupported. Jellyfin
  /// normally supplies the selected audio index; retain its decision if
  /// there is no usable audio metadata.
  MediaTrackInfo? selectedTrack(PlaybackPlan plan) {
    final tracks =
        plan.tracks.where((t) => t.type == 'Audio' && t.isExternal != true);
    final index = plan.serverAudioStreamIndex ?? plan.defaultAudioStreamIndex;
    final picked = (index == null
            ? null
            : tracks.where((t) => t.index == index).firstOrNull) ??
        tracks.where((t) => t.isDefault == true).firstOrNull ??
        tracks.firstOrNull;
    return picked;
  }

  String? selectedCodec(PlaybackPlan plan) =>
      canonicalMobileAudioCodec(selectedTrack(plan)?.codec);

  bool hasKnownIncompatibleAudio(PlaybackPlan plan) {
    final codec = selectedCodec(plan);
    return codec != null && !forContainer(plan.container).contains(codec);
  }
}

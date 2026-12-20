import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

abstract interface class MobileVideoCapabilities {
  Future<Set<String>> hevcProfiles();
  Future<bool> supportsHevc(MediaTrackInfo video);
}

class AndroidVideoCapabilities implements MobileVideoCapabilities {
  const AndroidVideoCapabilities();
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );
  static Future<Set<String>>? _profiles;

  Future<bool> supportsHardware(MediaTrackInfo video) async {
    final codec = video.codec?.trim().toLowerCase();
    final profile = video.profile?.trim().toLowerCase();
    final mode = switch (codec) {
      'hevc' || 'h265' || 'h.265' => hevcProfile(video),
      'h264' || 'avc' || 'avc1' => switch (profile) {
        'high 10' || 'high10' when (video.bitDepth ?? 10) <= 10 => 'avc-high10',
        _ when (video.bitDepth ?? 8) > 8 => null,
        'baseline' || 'constrained baseline' => 'avc-baseline',
        'main' => 'avc-main',
        'high' => 'avc-high',
        _ => null,
      },
      'vc1' => 'vc1',
      _ => extraVideoMode(video),
    };
    final width = video.width, height = video.height, fps = video.frameRate;
    if (mode == null || width == null || width <= 0 || height == null ||
        height <= 0 || fps == null || !fps.isFinite || fps <= 0) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('supportsExtraVideo', {
        'profile': mode, 'width': width, 'height': height, 'fps': fps,
        'bitrate': video.bitRate,
      }).timeout(const Duration(milliseconds: 900)) == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Set<String>> hevcProfiles() => _profiles ??= _readProfiles();

  static Future<Set<String>> _readProfiles() async {
    try {
      final profiles = await _channel.invokeListMethod<String>('hevcProfiles');
      return Set.unmodifiable({
        if (profiles?.contains('main') ?? false) 'main',
        if (profiles?.contains('main 10') ?? false) 'main 10',
      });
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }

  @override
  Future<bool> supportsHevc(MediaTrackInfo video) async {
    final width = video.width;
    final height = video.height;
    final fps = video.frameRate;
    final profile = hevcProfile(video);
    if (profile == null ||
        width == null ||
        width <= 0 ||
        height == null ||
        height <= 0 ||
        fps == null ||
        fps <= 0 ||
        !fps.isFinite) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('supportsHevc', {
            'profile': profile,
            'width': width,
            'height': height,
            'fps': fps,
            'bitrate': video.bitRate,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

String? hevcProfile(MediaTrackInfo video) {
  final profile = video.profile?.trim().toLowerCase();
  return switch (profile) {
    'main' when (video.bitDepth ?? 8) <= 8 => 'main',
    'main 10' || 'main10' when (video.bitDepth ?? 10) <= 10 => 'main 10',
    _ => null,
  };
}

bool isHevcTrack(MediaTrackInfo track) =>
    track.type == 'Video' &&
    const {'hevc', 'h265', 'h.265'}.contains(track.codec?.trim().toLowerCase());

abstract interface class MobileExtraVideoCapabilities {
  Future<Set<String>> modes();
  Future<bool> supports(MediaTrackInfo video);
}

class AndroidExtraVideoCapabilities implements MobileExtraVideoCapabilities {
  const AndroidExtraVideoCapabilities();
  static const _knownModes = {
    'vp8',
    'vp9-8',
    'vp9-10',
    'vp9-hdr10',
    'vp9-hlg',
    'av1-hdr10',
    'av1-hdr10plus',
    'av1-hlg',
    'av1-8',
    'av1-10',
    'mpeg2video',
    'mpeg4',
  };
  static Future<Set<String>>? _snapshot;

  @override
  Future<Set<String>> modes() => _snapshot ??= _discover();

  static Future<Set<String>> _discover() async {
    try {
      final result = await AndroidVideoCapabilities._channel
          .invokeListMethod<String>('extraVideoModes');
      return Set.unmodifiable(
          (result ?? const <String>[]).where(_knownModes.contains));
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }

  @override
  Future<bool> supports(MediaTrackInfo video) async {
    final mode = extraVideoMode(video);
    final width = video.width, height = video.height, fps = video.frameRate;
    if (mode == null ||
        width == null ||
        width <= 0 ||
        height == null ||
        height <= 0 ||
        fps == null ||
        fps <= 0 ||
        !fps.isFinite) {
      return false;
    }
    try {
      return await AndroidVideoCapabilities._channel
              .invokeMethod<bool>('supportsExtraVideo', {
            'profile': mode,
            'width': width,
            'height': height,
            'fps': fps,
            'bitrate': video.bitRate,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

String? extraVideoCodec(MediaTrackInfo video) {
  if (video.type != 'Video') return null;
  final name = video.codec?.trim().toLowerCase();
  return switch (name) {
    'vp8' || 'vp08' => 'vp8',
    'vp9' || 'vp09' => 'vp9',
    'av1' || 'av01' => 'av1',
    'mpeg2video' || 'mpeg4' => name,
    _ => null,
  };
}

String? extraVideoMode(MediaTrackInfo video) {
  final profile = video.profile?.trim().toLowerCase();
  final bits = video.bitDepth;
  return switch (extraVideoCodec(video)) {
    'vp8' when bits == null || bits == 8 => 'vp8',
    'mpeg2video' || 'mpeg4' when (bits ?? 8) == 8 => extraVideoCodec(video),
    'vp9'
        when (profile == 'profile 0' || profile == '0') &&
            (bits == null || bits == 8) =>
      'vp9-8',
    'vp9' when (profile == 'profile 2' || profile == '2') && bits == 10 =>
      'vp9-10',
    'av1' when profile == 'main' && (bits == 8 || bits == 10) => 'av1-$bits',
    _ => null,
  };
}

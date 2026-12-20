import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_device_video.dart';
import 'mobile_hdr_diagnostics.dart';

bool isHdr10TrialTrack(MediaTrackInfo video, {bool inferMain10Depth = false}) {
  String? normalize(String? value) => value?.trim().toLowerCase();
  final range = normalize(video.videoRangeType);
  final transfer = normalize(video.colorTransfer);
  final gamut = normalize(video.colorPrimaries);
  return isHevcTrack(video) &&
      !video.isDolbyVision &&
      (video.rpuPresentFlag ?? 0) <= 0 &&
      (video.elPresentFlag ?? 0) <= 0 &&
      video.hdr10PlusPresentFlag != true &&
      range == 'hdr10' &&
      hevcProfile(video) == 'main 10' &&
      (video.bitDepth == 10 || (inferMain10Depth && video.bitDepth == null)) &&
      ((transfer == null || transfer.isEmpty) ||
          const {'smpte2084', 'pq', 'st2084'}.contains(transfer)) &&
      ((gamut == null || gamut.isEmpty) ||
          const {'bt2020', 'bt.2020'}.contains(gamut)) &&
      (video.width ?? 0) > 0 &&
      (video.height ?? 0) > 0 &&
      video.frameRate != null &&
      video.frameRate!.isFinite &&
      video.frameRate! > 0;
}

abstract interface class MobileHdr10Capabilities {
  Future<bool> displaySupportsHdr10();
  Future<bool> supportsHdr10Video(MediaTrackInfo video);
}

class AndroidHdr10Capabilities implements MobileHdr10Capabilities {
  const AndroidHdr10Capabilities();
  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );

  @override
  Future<bool> displaySupportsHdr10() async =>
      (await AndroidHdrDisplayCapabilities.read())?.supportsHdr10 == true;

  @override
  Future<bool> supportsHdr10Video(MediaTrackInfo video) async {
    if (!isHdr10TrialTrack(video, inferMain10Depth: true)) return false;
    try {
      return await _channel.invokeMethod<bool>('supportsHdr10', {
            'width': video.width,
            'height': video.height,
            'fps': video.frameRate,
            if ((video.bitRate ?? 0) > 0) 'bitrate': video.bitRate,
          }).timeout(const Duration(milliseconds: 900)) ==
          true;
    } catch (_) {
      return false;
    }
  }
}

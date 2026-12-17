import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';

import 'mobile_hdr10_trial.dart';
import 'mobile_hdr_format.dart';
import 'mobile_hdr_surface_options.dart';

const nativeHdrSurfaceType = 'app.jellyfincinema/hdr_native_surface';

/// Image/unknown subtitle formats must stay on the texture renderer: the
/// Android direct decoder's surface does not compose mpv subtitle overlays.
bool canTryNativeHdr({
  required VideoDelivery delivery,
  required Iterable<MediaTrackInfo> tracks,
  MobileHdrRoute? route,
}) {
  if (delivery != VideoDelivery.directPlay) return false;
  final video = tracks.where((item) => item.type == 'Video').toList();
  return video.length == 1 &&
      (route == null
          ? isHdr10TrialTrack(video.single)
          : !route.usesMedia3 &&
              !route.toneMapToSdr &&
              route.output != MobileHdrFormat.sdrBase &&
              hdrSourceKind(video.single) == route.source &&
              hdrOutputOrder(route.source, codec: mobileHdrCodec(video.single))
                  .contains(route.output)) &&
      tracks.where((item) => item.type == 'Subtitle').every((track) {
        return const {
          'srt',
          'subrip',
          'ass',
          'ssa',
          'mov_text',
          'text',
          'webvtt',
          'vtt',
          'ttml',
        }.contains(track.codec?.trim().toLowerCase());
      });
}

class MobileNativeHdrView extends StatelessWidget {
  const MobileNativeHdrView({
    super.key,
    required this.aspect,
    required this.onReady,
  });

  final double aspect;
  final ValueChanged<MethodChannel> onReady;

  @override
  Widget build(BuildContext context) => Center(
        child: AspectRatio(
          aspectRatio: aspect,
          child: PlatformViewLink(
            viewType: nativeHdrSurfaceType,
            onCreatePlatformView: (create) => PlatformViewsService
                .initExpensiveAndroidView(
              id: create.id,
              viewType: nativeHdrSurfaceType,
              layoutDirection: TextDirection.ltr,
              onFocus: () => create.onFocusChanged(true),
            )
              ..addOnPlatformViewCreatedListener(create.onPlatformViewCreated)
              ..addOnPlatformViewCreatedListener(
                  (id) => onReady(MethodChannel('$nativeHdrSurfaceType/$id')))
              ..create(),
            surfaceFactory: (_, controller) => AndroidViewSurface(
              controller: controller as AndroidViewController,
              hitTestBehavior: PlatformViewHitTestBehavior.transparent,
              gestureRecognizers: const <Factory<
                  OneSequenceGestureRecognizer>>{},
            ),
          ),
        ),
      );
}

class MobileNativeHdrSession {
  MobileNativeHdrSession({
    required this.bridge,
    required this.read,
    required this.write,
    required this.stop,
    required this.current,
    required this.decodedFrame,
    required this.onLost,
    this.codec = 'hevc',
    this.acquireLimit = const Duration(milliseconds: 2200),
    this.verifyLimit = const Duration(seconds: 6),
    this.poll = const Duration(milliseconds: 90),
  });

  final MethodChannel bridge;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final Future<void> Function() stop;
  final bool Function() current, decodedFrame;
  final VoidCallback onLost;
  final String codec;
  final Duration acquireLimit, verifyLimit, poll;

  bool _leased = false, _lost = false, _closing = false;
  Future<bool>? _detachFuture;

  bool get _live => !_lost && !_closing && current();

  Future<bool> start(Future<void> Function() open) async {
    bridge.setMethodCallHandler((call) async {
      if (call.method != 'surfaceLost' || _closing) return;
      _lost = true;
      onLost();
    });
    try {
      final deadline = Stopwatch()..start();
      MobileHdrSurfaceHandle? surface;
      while (_live && deadline.elapsed < acquireLimit) {
        final response = await bridge
            .invokeMethod<Object?>('acquire')
            .timeout(const Duration(milliseconds: 450));
        if (response != null) {
          _leased = true;
          surface = MobileHdrSurfaceHandle.parse(response);
          break;
        }
        await Future<void>.delayed(poll);
      }
      if (!_live ||
          surface == null ||
          !const {'hevc', 'av1', 'vp9'}.contains(codec)) {
        return false;
      }

      for (final (key, value) in nativeHdrOptions(surface, codec: codec)) {
        if (!_live) return false;
        await write(key, value);
      }
      if (!_live ||
          int.tryParse((await read('options/wid')).trim()) != surface.window ||
          (await read('options/vo')).trim() != 'mediacodec_embed' ||
          await bridge
                  .invokeMethod<bool>('valid')
                  .timeout(const Duration(milliseconds: 450)) !=
              true) {
        return false;
      }
      await write('mute', 'yes');
      if (!_live || (await read('mute')).trim() != 'yes') return false;
      await open();
      final verifying = Stopwatch()..start();
      while (_live && verifying.elapsed < verifyLimit) {
        if (decodedFrame() &&
            isNativeHdrPath(
                await read('current-vo'), await read('hwdec-current'))) {
          if (!_live) return false;
          await write('mute', 'no');
          return _live;
        }
        await Future<void>.delayed(poll);
      }
    } catch (_) {
      // The route owns fallback and only makes it after a verified detach.
    }
    return false;
  }

  /// Never let MediaKit texture setup race a JNI Surface being used by mpv.
  Future<bool> detach() => _detachFuture ??= _detach();

  Future<bool> _detach() async {
    _closing = true;
    try {
      if (!_leased) return true;
      await stop();
      await write('vo', 'null');
      await write('wid', '0');
      if (int.tryParse((await read('options/wid')).trim()) != 0 ||
          (await read('options/vo')).trim() != 'null') {
        return false;
      }
      await write('mute', 'no');
      await bridge
          .invokeMethod<void>('release')
          .timeout(const Duration(milliseconds: 450));
      return true;
    } catch (_) {
      return false; // The Android process still owns an unverified lease.
    } finally {
      bridge.setMethodCallHandler(null);
    }
  }
}

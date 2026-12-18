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
  final videos = tracks.where((item) => item.type == 'Video').toList();
  if (videos.length != 1) return false;
  final video = videos.single;
  if (route?.dolby5ToSdr == true) {
    // The GPU renderer blends subtitles; the direct decoder below does not.
    return hdrSourceKind(video) == MobileHdrSourceKind.dv5;
  }
  return (route == null
          ? isHdr10TrialTrack(video)
          : !route.usesMedia3 &&
              !route.toneMapToSdr &&
              route.output != MobileHdrFormat.sdrBase &&
              hdrSourceKind(video) == route.source &&
              hdrOutputOrder(route.source, codec: mobileHdrCodec(video))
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

enum MobileDolby5Failure {
  surface('显示窗口未就绪'),
  open('原片未能打开'),
  decoder('未取得有效解码帧'),
  presentation('已解码，但 GPU 未收到画面'),
  renderer('GPU 渲染未就绪'),
  metadata('解码帧缺少杜比色彩数据'),
  profile('实际片源不是 P5'),
  target('未取得 SDR 输出'),
  none('');

  const MobileDolby5Failure(this.label);
  final String label;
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
    this.dolby5ToSdr = false,
    this.allowDolby5Software = false,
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
  final bool dolby5ToSdr, allowDolby5Software;
  final Duration acquireLimit, verifyLimit, poll;

  bool _leased = false, _lost = false, _closing = false, _ready = false;
  (int, int)? _pendingSize, _lastSize;
  Future<void>? _resize;
  Future<bool>? _detachFuture;

  MobileDolby5Failure dolby5Failure = MobileDolby5Failure.surface;

  bool get _live => !_lost && !_closing && current();

  Future<bool> start(Future<void> Function() open,
      {Future<void> Function()? runMutedPreroll}) async {
    bridge.setMethodCallHandler((call) async {
      if (_closing || _lost) return;
      if (call.method == 'surfaceLost') {
        _lost = true;
        onLost();
      } else if (call.method == 'surfaceSize') {
        final size = call.arguments;
        if (size is! Map) return;
        final w = size['width'], h = size['height'];
        if (w is int &&
            h is int &&
            w > 0 &&
            h > 0 &&
            w <= 16384 &&
            h <= 16384) {
          _pendingSize = (w, h);
          _queueResize();
        }
      }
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

      _lastSize = (surface.width, surface.height);
      for (final (key, value) in nativeHdrOptions(surface,
          codec: codec,
          dolby5ToSdr: dolby5ToSdr,
          allowDolby5Software: allowDolby5Software)) {
        if (!_live) return false;
        await write(key, value);
      }
      if (!_live ||
          int.tryParse((await read('options/wid')).trim()) != surface.window ||
          (await read('options/vo')).trim() !=
              (dolby5ToSdr ? 'gpu-next' : 'mediacodec_embed') ||
          await bridge
                  .invokeMethod<bool>('valid')
                  .timeout(const Duration(milliseconds: 450)) !=
              true) {
        return false;
      }
      await write('mute', 'yes');
      if (!_live || (await read('mute')).trim() != 'yes') return false;
      if (dolby5ToSdr) dolby5Failure = MobileDolby5Failure.open;
      await open();
      if (dolby5ToSdr) {
        if (!_live) return false;
        await runMutedPreroll?.call();
        dolby5Failure = MobileDolby5Failure.decoder;
      }
      final verifying = Stopwatch()..start();
      while (_live && verifying.elapsed < verifyLimit) {
        // P5 can use mpv's frame/target properties directly; don't depend
        // on Media Kit's independent asynchronous video-params observer.
        if ((dolby5ToSdr || decodedFrame()) && await _verifiedOutput()) {
          if (!_live) return false;
          await write('mute', 'no');
          _ready = _live;
          _queueResize();
          return _live;
        }
        await Future<void>.delayed(poll);
      }
    } catch (_) {
      // The route owns fallback and only makes it after a verified detach.
    }
    return false;
  }

  Future<bool> _verifiedOutput() async {
    if (!dolby5ToSdr) {
      return isNativeHdrPath(
          await read('current-vo'), await read('hwdec-current'));
    }
    Future<String> property(String key) =>
        read(key).catchError((Object _) => '');
    final (
      renderer,
      decoder,
      decodedWidth,
      width,
      matrix,
      profile,
      gamma,
      primaries
    ) = await (
      property('current-vo'),
      property('hwdec-current'),
      property('video-dec-params/w'),
      property('video-out-params/w'),
      property('video-out-params/colormatrix'),
      // Track profile and decoded frame matrix are independent signals.
      property('current-tracks/video/dolby-vision-profile'),
      property('video-target-params/gamma'),
      property('video-target-params/primaries'),
    ).wait;
    if ((int.tryParse(width.trim()) ?? 0) <= 0) {
      if ((int.tryParse(decodedWidth.trim()) ?? 0) > 0) {
        dolby5Failure = MobileDolby5Failure.presentation;
      }
      return false;
    }
    if (renderer.trim() != 'gpu-next') {
      dolby5Failure = MobileDolby5Failure.renderer;
    } else if (decoder.trim() != 'mediacodec-copy' &&
        !(allowDolby5Software && decoder.trim() == 'no')) {
      dolby5Failure = MobileDolby5Failure.decoder;
    } else if (matrix.trim() != 'dolbyvision') {
      dolby5Failure = MobileDolby5Failure.metadata;
    } else if (profile.trim().isNotEmpty && profile.trim() != '5') {
      dolby5Failure = MobileDolby5Failure.profile;
    } else {
      final verified = isDolby5SdrOutput(
        renderer: renderer,
        decoder: decoder,
        matrix: matrix,
        profile: profile,
        targetGamma: gamma,
        targetPrimaries: primaries,
        allowSoftware: allowDolby5Software,
      );
      dolby5Failure =
          verified ? MobileDolby5Failure.none : MobileDolby5Failure.target;
      return verified;
    }
    return false;
  }

  Future<bool> hasLiveSurface() async {
    if (!_live || !_ready) return false;
    try {
      return await bridge
                  .invokeMethod<bool>('valid')
                  .timeout(const Duration(milliseconds: 450)) ==
              true &&
          _live;
    } catch (_) {
      return false;
    }
  }

  void _queueResize() {
    if (!_ready || !_live || _pendingSize == null || _resize != null) return;
    _resize = _applyResize().whenComplete(() {
      _resize = null;
      if (_pendingSize != null) _queueResize();
    });
  }

  Future<void> _applyResize() async {
    while (_live && _ready && _pendingSize != null) {
      final size = _pendingSize!;
      _pendingSize = null;
      if (size == _lastSize) continue;
      try {
        // Same Java Surface reference, new buffer geometry. Don't reset vo,
        // reload the media or change the color path when the OS resizes PiP.
        await write('android-surface-size', '${size.$1}x${size.$2}');
        _lastSize = size;
      } catch (_) {
        // A genuine Surface loss has its own signal and safe detach path.
      }
    }
  }

  /// Never let MediaKit texture setup race a JNI Surface being used by mpv.
  Future<bool> detach() => _detachFuture ??= _detach();

  Future<bool> _detach() async {
    _closing = true;
    try {
      await _resize;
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

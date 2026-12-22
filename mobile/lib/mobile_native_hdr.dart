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
import 'mobile_startup_failure.dart';
import 'mobile_startup_timing.dart';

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
    this.pq = false,
  });

  final double aspect;
  final bool pq;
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
              creationParams: <String, Object>{'pq': pq},
              creationParamsCodec: const StandardMessageCodec(),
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
    this.pq = false,
    this.manualSoftware = false,
    this.pictureOptions = const [],
    this.receivedBytes,
    this.acquireLimit = MobileStartupTiming.surfaceLimit,
    this.inputLimit = MobileStartupTiming.inputIdleLimit,
    this.verifyLimit = MobileStartupTiming.frameLimit,
    this.poll = MobileStartupTiming.poll,
  });

  MobileStartupIssue startupIssue = (
    kind: MobileStartupFailure.surfaceUnavailable,
    message: '未取得原生显示窗口',
  );

  final MethodChannel bridge;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final Future<void> Function() stop;
  final bool Function() current, decodedFrame;
  final int? Function()? receivedBytes;
  final VoidCallback onLost;
  final String codec;
  final bool pq, manualSoftware;
  final List<(String, String)> pictureOptions;
  String? _savedVideoTrack;
  final Duration acquireLimit, inputLimit, verifyLimit, poll;

  bool _leased = false, _lost = false, _closing = false, _ready = false;
  (int, int)? _pendingSize, _lastSize;
  Future<void>? _resize;
  Future<bool>? _detachFuture;

  bool get _live => !_lost && !_closing && current();

  Future<bool> start(Future<void> Function() open) async {
    bridge.setMethodCallHandler((call) async {
      if (_closing || _lost) return;
      if (call.method == 'surfaceLost') {
        _lost = true;
        startupIssue = call.arguments == 'pq-bridge-failed'
            ? (
                kind: MobileStartupFailure.outputChainUnavailable,
                message: '无法建立 10-bit PQ 输出'
              )
            : (
                kind: MobileStartupFailure.surfaceUnavailable,
                message: '原生显示窗口已丢失'
              );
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
          (!pq && !const {'hevc', 'av1', 'vp9'}.contains(codec))) {
        return false;
      }

      startupIssue = (
        kind: MobileStartupFailure.outputChainUnavailable,
        message: '未能建立所需的原生显示输出',
      );
      _lastSize = (surface.width, surface.height);
      final options = pq
          ? mpvPictureToHdrOptions(surface, pictureOptions,
              manualSoftware: manualSoftware)
          : nativeHdrOptions(surface, codec: codec);
      _savedVideoTrack = (await read('options/vid')).trim();
      for (final (key, value) in options) {
        if (!_live) return false;
        await write(key, value);
      }
      if (!_live ||
          int.tryParse((await read('options/wid')).trim()) != surface.window ||
          (await read('options/vo')).trim() !=
              (pq ? 'gpu' : 'mediacodec_embed') ||
          await bridge
                  .invokeMethod<bool>('valid')
                  .timeout(const Duration(milliseconds: 450)) !=
              true) {
        return false;
      }
      if ((await read('options/vid')).trim() != 'auto' ||
          (pq &&
              manualSoftware &&
              (await read('options/hwdec')).trim() != 'no')) {
        return false;
      }
      await write('mute', 'yes');
      if (!_live || (await read('mute')).trim() != 'yes') return false;
      startupIssue = (
        kind: MobileStartupFailure.decoderOrNoFrame,
        message: '未收到视频输入格式',
      );
      await open();
      final inputReady = await MobileStartupTiming.waitForMpvVideo(
        read: read,
        current: () => _live,
        decoded: decodedFrame,
        receivedBytes: receivedBytes,
        idleLimit: inputLimit,
        poll: poll,
      );
      if (!_live || !inputReady) return false;
      startupIssue = (
        kind: MobileStartupFailure.decoderOrNoFrame,
        message: '未取得可验证的原生显示首帧',
      );
      final verifying = Stopwatch()..start();
      var frameSeen = false;
      while (_live && verifying.elapsed < verifyLimit) {
        final vo = await read('current-vo');
        final hwdec = await read('hwdec-current');
        final ready = pq
            ? vo.trim() == 'gpu' &&
                (manualSoftware
                    ? const {'', 'no'}.contains(hwdec.trim())
                    : hwdec.trim() == 'mediacodec-copy') &&
                await bridge
                        .invokeMethod<bool>('pqShown')
                        .timeout(const Duration(milliseconds: 450)) ==
                    true
            : isNativeHdrPath(vo, hwdec);
        final decoded = pq
            ? (await read('video-params/pixelformat')).trim().isNotEmpty
            : decodedFrame();
        if (decoded && !frameSeen) {
          frameSeen = true;
          verifying.reset();
        }
        if (decoded && ready) {
          if (!_live) return false;
          await write('mute', 'no');
          _ready = _live;
          _queueResize();
          return _live;
        }
        if (decoded &&
            pq &&
            vo.trim() == 'gpu' &&
            (manualSoftware
                ? const {'', 'no'}.contains(hwdec.trim())
                : hwdec.trim() == 'mediacodec-copy')) {
          startupIssue = (
            kind: MobileStartupFailure.notPresented,
            message: '已出帧，GPU 未提交 PQ 画面',
          );
        }
        await Future<void>.delayed(poll);
      }
    } on Exception catch (error) {
      debugPrint('Native video startup failed: ${error.runtimeType}');
      if (error is PlatformException &&
          error.code == 'pq_surface_unavailable') {
        startupIssue = (
          kind: MobileStartupFailure.outputChainUnavailable,
          message: '无法建立 10-bit PQ 输出'
        );
      }
      startupIssue = (
        kind: startupIssue.kind,
        message: '${startupIssue.message}（${error.runtimeType}）',
      );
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
      if (_leased) {
        await stop();
        await write('vo', 'null');
        await write('wid', '0');
        if (int.tryParse((await read('options/wid')).trim()) != 0 ||
            (await read('options/vo')).trim() != 'null') {
          return false;
        }
        if (_savedVideoTrack case final previous? when previous.isNotEmpty) {
          await write('vid', previous);
        }
        await write('mute', 'no');
      }
      await bridge
          .invokeMethod<void>('release')
          .timeout(const Duration(seconds: 2));
      return true;
    } on Exception catch (error) {
      debugPrint('Native video window teardown failed: ${error.runtimeType}');
      return false;
    } finally {
      bridge.setMethodCallHandler(null);
    }
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'mobile_lan_http.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_device_audio.dart';
import 'mobile_diagnostics_panel.dart';
import 'mobile_hdr_diagnostics.dart';
import 'mobile_hdr_surface_options.dart';
import 'mobile_source_policy.dart';
import 'mobile_video_options.dart';

const _surfaceType = 'app.jellyfincinema/hdr_native_surface';

/// An isolated A/B test. Uses the same libmpv, but does not instantiate
/// VideoController or any Flutter texture. No Jellyfin progress is written.
class MobileHdrSurfacePage extends StatefulWidget {
  const MobileHdrSurfacePage(
      {super.key, required this.api, required this.item});
  final JellyfinApi api;
  final JellyfinItem item;

  @override
  State<MobileHdrSurfacePage> createState() => _MobileHdrSurfacePageState();
}

class _MobileHdrSurfacePageState extends State<MobileHdrSurfacePage>
    with WidgetsBindingObserver {
  late final _player =
      Player(configuration: const PlayerConfiguration(vo: 'null'));
  late final Future<void> _prepare;
  Future<void>? _opening, _shutdown;
  MethodChannel? _bridge;
  Timer? _guard;
  StreamSubscription<String>? _errors;
  MobileVideoSource? _source;
  bool _closed = false, _verified = false, _checking = false, _leased = false;
  String? _error;

  NativePlayer get _engine => _player.platform as NativePlayer;
  bool get _live => mounted && !_closed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prepare = Future<void>.microtask(_prepareSource);
  }

  Future<void> _prepareSource() async {
    try {
      final audio = await MobileAudioCapabilities.probe(_player);
      if (!_live) return;
      final source = await negotiateMobileHdr10Trial(widget.api, widget.item,
          audio: audio);
      if (_live) setState(() => _source = source);
    } on JellyfinApiException catch (error) {
      _terminate(error.message);
    } catch (_) {
      _terminate('原生试播未能取得原片。可返回后使用原有的纹理试播。');
    }
  }

  void _viewCreated(int id) {
    if (!_live || _opening != null) return;
    final bridge = MethodChannel('$_surfaceType/$id');
    _bridge = bridge;
    bridge.setMethodCallHandler((call) async {
      if (call.method == 'surfaceLost') {
        _terminate('原生显示表面已断开，试播已停止。请返回后重开。');
      }
    });
    _opening = Future<void>.microtask(() => _openOnSurface(bridge));
  }

  Future<void> _openOnSurface(MethodChannel bridge) async {
    try {
      MobileHdrSurfaceHandle? surface;
      final surfaceWait = Stopwatch()..start();
      while (_live &&
          surface == null &&
          surfaceWait.elapsed < const Duration(seconds: 4)) {
        final response = await bridge
            .invokeMethod<Object?>('acquire')
            .timeout(const Duration(milliseconds: 450));
        if (response != null) _leased = true;
        surface = MobileHdrSurfaceHandle.parse(response);
        if (response != null && surface == null) break;
        if (surface == null) {
          await Future<void>.delayed(const Duration(milliseconds: 72));
        }
      }
      if (!_live) return;
      if (surface == null) {
        _terminate('原生显示表面没有就绪。未切换到其他播放路径。');
        return;
      }

      _errors = _player.stream.error.listen((_) {
        _terminate('原生显示路径无法继续。未自动切回其他播放路径。');
      });

      for (final (key, value) in nativeHdrOptions(surface)) {
        if (!_live) return;
        await _engine.setProperty(key, value);
      }
      if (!_live) return;
      final bound = await _engine.getProperty('options/wid');
      final output = await _engine.getProperty('options/vo');
      if (!_live) return;
      if (int.tryParse(bound.trim()) != surface.window ||
          output.trim() != 'mediacodec_embed' ||
          await bridge.invokeMethod<bool>('valid') != true) {
        _terminate('原生显示路径未能绑定到播放器。没有切换到纹理输出。');
        return;
      }

      // Never let an unverified fallback play audio-only during startup.
      await _engine.setProperty('mute', 'yes');
      if (!_live) return;
      if ((await _engine.getProperty('mute')).trim() != 'yes') {
        _terminate('无法确认试播启动保护，原生路径未开启。');
        return;
      }
      if (!_live) return;
      final media =
          MobileLanMedia.resolve(widget.api, _source!.url, image: false);
      if (media.relay) await protectLanMpv(_engine);
      if (!_live) return;
      await _player.open(
        Media(media.url.toString(), httpHeaders: media.headers),
      );
      final startup = Stopwatch()..start();
      while (_live && startup.elapsed < const Duration(seconds: 10)) {
        if (await _readActivePath()) {
          if (!_live) return;
          await _engine.setProperty('mute', 'no');
          if (!_live) return;
          setState(() => _verified = true);
          _guard = Timer.periodic(const Duration(milliseconds: 750),
              (_) => unawaited(_verifyStillNative()));
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      if (_live) _terminate('没有读到原生输出与 MediaCodec 硬解同时生效，试播已停止。');
    } catch (_) {
      if (_live) _terminate('无法打开原生显示路径。请返回，或选择原有的纹理试播。');
    }
  }

  Future<bool> _readActivePath() async {
    final (output, decoder) = await (
      _engine.getProperty('current-vo'),
      _engine.getProperty('hwdec-current'),
    ).wait;
    return isNativeHdrPath(output, decoder) &&
        _player.state.videoParams.w != null &&
        _player.state.videoParams.w! > 0;
  }

  Future<void> _verifyStillNative() async {
    if (!_live || _checking || !_player.state.playing) return;
    _checking = true;
    try {
      final active = await _readActivePath();
      if (_live && !active) _terminate('原生输出或硬解已断开，试播已停止。');
    } catch (_) {
      if (_live) _terminate('无法确认原生输出仍在工作，试播已停止。');
    } finally {
      _checking = false;
    }
  }

  void _terminate(String? reason) {
    if (_closed) return;
    _closed = true;
    _guard?.cancel();
    if (reason != null && mounted) setState(() => _error = reason);
    _shutdown ??= _release();
    unawaited(_shutdown!);
  }

  Future<void> _release() async {
    // Operations are single-writer: finish startup before disposing the context.
    // Leaving or losing the surface during open prevents all subsequent writes.
    await _prepare;
    await _opening;
    await _errors?.cancel();
    var detached = false;
    try {
      await _player.stop();
      if (_leased) {
        await _engine.setProperty('vo', 'null');
        await _engine.setProperty('wid', '0');
        detached =
            int.tryParse((await _engine.getProperty('options/wid')).trim()) ==
                0;
      }
    } catch (_) {
      // Retain the JNI ref if detach cannot be verified; app process owns it.
    }
    try {
      await _player.dispose();
      if (detached) await _bridge?.invokeMethod<void>('release');
    } catch (_) {
      // Do not free a reference if native player teardown failed.
    } finally {
      _bridge?.setMethodCallHandler(null);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _terminate('离开应用后原生试播已停止。请返回后重开。');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _terminate(null);
    super.dispose();
  }

  Future<Map<String, String>> _diagnose() async {
    if (!_live || !_verified) return const {};
    final result = await MobileHdrDiagnostics.read(
      plan: _source!.plan,
      surface: MobileHdrSurfacePath.nativeDirect,
      property: (key) async {
        if (!_live) return null;
        try {
          return await _engine
              .getProperty(key)
              .timeout(const Duration(milliseconds: 450));
        } catch (_) {
          return null;
        }
      },
    );
    return !_live
        ? const {}
        : {
            '协商的送流方式': '原画直放',
            'HDR10 原片试播': '原生显示路径，真实屏幕输出仍待独立确认。',
            '当前硬解': 'MediaCodec',
            '当前渲染器': 'mediacodec_embed',
            ...result.rows,
          };
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final video = source?.plan.videoTrack;
    final ratio = video != null && video.width != null && video.height != null
        ? (video.width! / video.height!).clamp(.24, 5.0).toDouble()
        : 16 / 9;
    return Scaffold(
      appBar: AppBar(
        title: const Text('HDR10 原生显示试播'),
        actions: [
          IconButton(
            tooltip: '播放诊断',
            icon: const Icon(Icons.monitor_heart_outlined),
            onPressed: _verified && !_closed
                ? () => showMobileDiagnostics(context, read: _diagnose)
                : null,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _error != null
                  ? Center(
                      child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ))
                  : source == null
                      ? const Center(child: CircularProgressIndicator())
                      : ColoredBox(
                          color: Colors.black,
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: ratio,
                              child: PlatformViewLink(
                                viewType: _surfaceType,
                                onCreatePlatformView: (create) {
                                  return PlatformViewsService
                                      .initExpensiveAndroidView(
                                    id: create.id,
                                    viewType: _surfaceType,
                                    layoutDirection: TextDirection.ltr,
                                    onFocus: () => create.onFocusChanged(true),
                                  )
                                    ..addOnPlatformViewCreatedListener(
                                        create.onPlatformViewCreated)
                                    ..addOnPlatformViewCreatedListener(
                                        _viewCreated)
                                    ..create();
                                },
                                surfaceFactory: (_, controller) =>
                                    AndroidViewSurface(
                                  controller:
                                      controller as AndroidViewController,
                                  hitTestBehavior:
                                      PlatformViewHitTestBehavior.transparent,
                                  gestureRecognizers: const <Factory<
                                      OneSequenceGestureRecognizer>>{},
                                ),
                              ),
                            ),
                          ),
                        ),
            ),
            if (_error == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Row(children: [
                  if (_verified)
                    StreamBuilder<bool>(
                      stream: _player.stream.playing,
                      initialData: _player.state.playing,
                      builder: (_, state) => IconButton(
                        tooltip: state.data == true ? '暂停' : '播放',
                        onPressed: _live
                            ? () => unawaited(_player.playOrPause())
                            : null,
                        icon: Icon(state.data == true
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded),
                      ),
                    ),
                  Expanded(
                    child: Text(
                        _verified
                            ? 'MediaCodec → SurfaceView · 实际 HDR 输出未确认'
                            : '正在确认原生显示和硬解…',
                        style: const TextStyle(fontSize: 12)),
                  ),
                  if (_verified)
                    StreamBuilder<Duration>(
                      stream: _player.stream.position,
                      initialData: _player.state.position,
                      builder: (_, state) => Text(
                          mobilePlaybackClock(state.data ?? Duration.zero)),
                    ),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_delivery.dart';
import 'package:jellyfin_universal_player/playback_reporter.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:jellyfin_universal_player/video_playback_reporting.dart';
import 'package:jellyfin_universal_player/video_audio_timing.dart';
import 'package:jellyfin_universal_player/video_chapters.dart';
import 'package:jellyfin_universal_player/video_segments.dart';
import 'package:jellyfin_universal_player/video_trickplay.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
// Android's public setSize is unsupported in media_kit_video 2.0.1. Own
// its source-size updates only while the user opts into viewport scaling.
// ignore: implementation_imports
import 'package:media_kit_video/src/video_controller/android_video_controller/real.dart';

import 'mobile_audio_diagnostics.dart';
import 'mobile_device_audio.dart';
import 'mobile_decoder_choice.dart';
import 'mobile_hdr_server_fallback.dart';
import 'mobile_server_audio_fallback.dart';
import 'mobile_dolby_engine.dart';
import 'mobile_dolby_compatibility.dart';
import 'mobile_dolby_quality.dart';
import 'mobile_media3_subtitles.dart';
import 'mobile_advanced_audio.dart';
import 'mobile_lan_http.dart';
import 'mobile_playback_session.dart';
import 'mobile_picture_quality.dart';
import 'mobile_playback_visibility.dart';
import 'mobile_playback_presentation.dart';
import 'mobile_hdr_diagnostics.dart';
import 'mobile_hdr_format.dart';
import 'mobile_hdr_sdr.dart';
import 'mobile_home.dart' show CinemaArtwork;
import 'mobile_network_recovery.dart';
import 'mobile_output_badge.dart';
import 'mobile_software_video.dart';
import 'mobile_native_hdr.dart';
import 'mobile_episode_picker.dart';
import 'mobile_episode_autoplay.dart';
import 'mobile_playback_exit.dart';
import 'mobile_playback_smoothness.dart';
import 'mobile_source_policy.dart';
import 'mobile_startup_recovery.dart';
import 'mobile_startup_backdrop.dart';
import 'mobile_secondary_subtitle.dart';
import 'mobile_subtitle_selection.dart';
import 'mobile_trickplay.dart';
import 'mobile_track_button.dart';
import 'mobile_video_options.dart';
import 'mobile_video_output_settings.dart';
import 'mobile_video_cache.dart';
import 'mobile_video_chrome.dart';
import 'mobile_video_pip.dart';
import 'mobile_video_audio_focus.dart';
import 'mobile_video_gestures.dart';
import 'mobile_video_status.dart';
import 'mobile_player_panel.dart';

// Keep the conservative/default profile available to the Android baseline test.
final mobileVideoProfile = androidSourceProfile(MobileSourceMode.originalOnly);
const _vidzerRouting = bool.fromEnvironment('CINEMA_VIDZER_ROUTING');
const _media3P7Base = bool.fromEnvironment('CINEMA_MEDIA3_RC');

class MobileVideoPage extends StatefulWidget {
  const MobileVideoPage({
    super.key,
    required this.api,
    required this.item,
    this.sourceMode = MobileSourceMode.originalOnly,
    this.videoOutput,
    this.decoderChoice = MobileDecoderChoice.hardware,
    this.decoderResume,
    this.decoderMediaSourceId,
    this.highBitrateCache = false,
    this.audioOutput = MobileAudioOutput.pcm,
    this.hdr10Trial = false,
    this.episodeTracks = const MobileEpisodeTracks(),
    this.startFullscreen = true,
    this.presentation,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final MobileSourceMode sourceMode;
  final MobileVideoOutputSettings? videoOutput;
  final MobileDecoderChoice decoderChoice;
  final Duration? decoderResume;
  final String? decoderMediaSourceId;
  final bool highBitrateCache;
  final MobileAudioOutput audioOutput;
  final bool hdr10Trial;
  final MobileEpisodeTracks episodeTracks;
  final bool startFullscreen;
  final MobilePlaybackPresentation? presentation;

  @override
  State<MobileVideoPage> createState() => _MobileVideoPageState();
}

class _MobileVideoPageState extends State<MobileVideoPage>
    with WidgetsBindingObserver {
  late final _playback = MobilePlaybackSession(
    Player(
        configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn)),
    videoAudioFocus: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? MobileVideoAudioFocus(onPaused: _onVideoAudioPaused)
        : null,
  );

  void _onVideoAudioPaused(MobileVideoAudioPause reason) {
    if (!mounted || _leaving || _background) return;
    _cancelAutoplay();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(switch (reason) {
        MobileVideoAudioPause.denied => '当前无法获取音频焦点，请稍后点击继续播放。',
        MobileVideoAudioPause.focusLost => '音频被其他应用占用，已暂停。',
        MobileVideoAudioPause.outputDisconnected => '耳机或蓝牙音频已断开，已暂停。',
      }),
    ));
  }

  late final _player = Player(platformPlayer: _playback);
  MobileMpvDirectAudio? _mpvDirectAudio;
  Timer? _mpvAudioWatch;
  bool _mpvAudioChanging = false;
  bool get _watchHdmi => widget.audioOutput == MobileAudioOutput.hdmi;

  Future<void> _refreshMpvAudio() async {
    final guard = _mpvDirectAudio;
    if (guard == null || !_watchHdmi) return;
    await guard.refresh(_player.state.track.audio,
        atNormalRate: _player.state.rate == 1,
        current: () =>
            mounted &&
            !_leaving &&
            _opened &&
            !_background &&
            !_mpvAudioChanging &&
            _playback.native != null);
  }

  Completer<MethodChannel?>? _dolbySurface;
  Future<DolbyStartup>? _dolbyOpening;
  MobileDolbyEngine? _dolby;
  MobileMedia3Subtitles? _media3Subtitles;
  MediaTrackInfo? _explicitAudio;
  bool _dolbyVisible = false, _dolbyReady = false;
  bool _media3SoftwareVideo = false;
  bool _media3VerifyHdr10Plus = false;
  bool _sdrPending = false, _sdrVerified = false, _sdrNetworkFailure = false;
  int _dolbyViewGeneration = 0;
  final _visibility = MobilePlaybackVisibility();

  bool get _media3Recovering => _dolby?.recovering == true;

  void _dolbySurfaceReady(MethodChannel channel) {
    final pending = _dolbySurface;
    if (pending != null && !pending.isCompleted) pending.complete(channel);
  }

  Future<DolbyStartup> _tryDolby(MobileVideoSource source,
      {bool startPaused = false,
      bool strictSurface = false,
      bool softwareVideo = false,
      bool sdrToHdr = false,
      bool pictureProcessing = false,
      bool expectServerSdr = false,
      bool serverAudioOnly = false}) async {
    final verifyHdr10Plus = source.hdrRoute?.output == MobileHdrFormat.hdr10Plus &&
        source.hdrRoute?.baseLayer == true;
    _dolbySurface = Completer<MethodChannel?>();
    setState(() {
      ++_dolbyViewGeneration;
      _media3SoftwareVideo = softwareVideo;
      _media3VerifyHdr10Plus = verifyHdr10Plus;
      _dolbyVisible = true;
    });
    final channel = await _dolbySurface!.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => null,
    );
    if (channel == null || !mounted || _leaving) {
      return DolbyStartup.unsupported;
    }
    if (!await _visibility.whenVisible() || !mounted || _leaving) {
      return DolbyStartup.unsupported;
    }
    late final MobileDolbyEngine engine;
    engine = MobileDolbyEngine(channel,
        strictSurface: strictSurface,
        sdrToHdr: sdrToHdr,
        pictureProcessing: pictureProcessing,
        expectServerSdr: expectServerSdr,
        serverAudioOnly: serverAudioOnly,
        originalLocalTracks: _vidzerRouting && !expectServerSdr && !serverAudioOnly,
        originalSdr: source.delivery == VideoDelivery.directPlay &&
            !source.plan.isHdr && !sdrToHdr && !expectServerSdr && !serverAudioOnly,
        onTrackNotice: (message) {
          if (mounted && !_leaving && identical(engine, _dolby)) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text(message)),
            );
          }
        },
        hdmiAudio: widget.audioOutput == MobileAudioOutput.hdmi &&
            source.hdrRoute?.media3Hdr10Base != true,
        onRecoveryChanged: (_) {
      if (mounted && !_leaving && identical(engine, _dolby)) setState(() {});
    });
    _dolby = engine;
    _media3Subtitles = MobileMedia3Subtitles(
      engine: engine,
      current: () =>
          _canUseTools && _originalTimeline && identical(_dolby, engine),
      available: _externalSubtitles,
      primaryExternal: () => _subtitles.external,
      download: widget.api.downloadSubtitle,
    );
    _playback.attachAlternate(engine);
    try {
      await _openCurrentFile(source, startPaused: startPaused)
          .timeout(const Duration(seconds: 3));
      final result = await engine.waitForStartup(
        timeout: Duration(
            seconds: expectServerSdr || serverAudioOnly ? 20 : (verifyHdr10Plus ? 6 : 9)),
      );
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      if (result != DolbyStartup.ready) return result;
      if (!_episodeTracks.empty || _explicitAudio != null) await _restoreEpisodeTracks();
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      if (_background) await _player.pause();
      if (engine.terminalFailure case final failed?) return failed;
      await engine.unmute();
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      if (engine.terminalFailure case final failed?) return failed;
      setState(() {
        _dolbyReady = true;
        _hasShownInitialPicture = true;
      });
      return DolbyStartup.ready;
    } catch (_) {
      return DolbyStartup.unsupported;
    }
  }

  Future<void> _useMpvAfterDolby() async {
    await _playback.usePrimary();
    _dolby = null;
    _media3Subtitles = null;
    if (mounted && !_leaving) {
      setState(() {
        _dolbyReady = false;
        _dolbyVisible = false;
      });
    }
  }

  VideoController? _video;
  MobileNativeHdrSession? _nativeHdr;
  Completer<MethodChannel?>? _nativeSurface;
  Future<bool>? _nativeOpening;
  Future<void>? _nativeFallback;
  bool _nativeVisible = false, _nativeActive = false;
  bool _mpvPqRequested = false;
  int _nativeViewGeneration = 0;
  bool _dolbyQualityReady = false;
  bool _dolbyQualityAttempt = false;
  MobileDolbyQuality? _dolbyQuality;
  String? _qualityStartupFailure;
  bool get _mpvPqReady => _mpvPqRequested && _nativeActive && !_nativeFailed;
  bool _nativeFailed = false, _nativeNetworkFailure = false;
  bool _videoFullscreen = false, _waitingToReplaceNative = false;
  bool _disposeStarted = false;

  bool get _nativeCurrent =>
      mounted &&
      !_leaving &&
      !_disposeStarted &&
      _nativeVisible &&
      !_nativeFailed;

  Future<void> _prepareTexture() async {
    if (!mounted || _leaving) return;
    if (_video == null) {
      setState(() {
        _nativeVisible = false;
        _nativeActive = false;
        final preferSoftware = _source?.softwareDecode == true;
        _video = VideoController(
          _playback.primary,
          configuration: VideoControllerConfiguration(
            enableHardwareAcceleration: !preferSoftware,
            hwdec: preferSoftware ? 'no' : null,
          ),
        );
      });
    }
    await _video!.platform.future.timeout(const Duration(seconds: 4));
  }

  bool get _allowSdrToneMap =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      !widget.hdr10Trial;

  Future<bool> _tryLocalSdr(MobileVideoSource source,
      {bool manualSoftware = false, bool hardwareOnly = false}) async {
    final native = _playback.native;
    final route = source.hdrRoute;
    final track = source.plan.videoTrack;
    if (native == null || route == null || track == null) return false;
    bool current() => mounted && !_leaving && identical(source, _source);
    final revision = _visibility.revision;
    _sdrNetworkFailure = false;
    setState(() => _sdrPending = true);
    Future<String> read(String key) async {
      try {
        return await native
            .getProperty(key, waitForInitialization: false)
            .timeout(const Duration(milliseconds: 450));
      } catch (_) {
        return '';
      }
    }

    final profile = MobileHdrSdrSession(
      read: read,
      write: (key, value) => native
          .setProperty(key, value, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450)),
    );
    try {
      await _prepareTexture();
      if (!current() || !await _visibility.whenVisible() || !current()) {
        return false;
      }
      if (!await profile.prepare(
          current: current,
          manualSoftware: manualSoftware,
          hardwareOnly: hardwareOnly,
        ) || !current()) {
        return false;
      }
      _openingFile = _openCurrentFile(source, startPaused: true);
      await _openingFile!.timeout(const Duration(seconds: 9));
      final verification = Stopwatch()..start();
      while (current() && verification.elapsed < const Duration(seconds: 7)) {
        if (!await _visibility.whenVisible() ||
            !current() ||
            _sdrNetworkFailure) {
          break;
        }
        final values = await Future.wait([
          read('current-vo'),
          read('video-out-params/gamma'),
          read('video-out-params/pixelformat'),
          read('hwdec-current'),
          read('video-target-params/gamma'),
          read('video-target-params/primaries'),
          read('video-out-params/w'),
        ]);
        if (!current()) return false;
        if ((int.tryParse(values[6].trim()) ?? 0) > 0 &&
            MobileHdrSdrSession.validFrame(
              base: route.output,
              renderer: values[0],
              gamma: values[1],
              pixelFormat: values[2],
              activeDecoder: values[3],
              softAllowed: manualSoftware || !hardwareOnly,
              requireSoftware: manualSoftware,
              targetGamma: values[4],
              targetPrimaries: values[5],
            )) {
          if (!_episodeTracks.empty || _explicitAudio != null) await _restoreEpisodeTracks();
          if (!current()) return false;
          setState(() {
            _sdrVerified = true;
            _hasShownInitialPicture = true;
          });
          if (!_background && revision == _visibility.revision) {
            await _player.play();
          }
          return true;
        }
        await Future<void>.delayed(const Duration(milliseconds: 140));
      }
      return false;
    } catch (_) {
      if (_sdrVerified && current()) setState(() => _sdrVerified = false);
      return false;
    } finally {
      if (current()) {
        if (!_sdrVerified) {
          try {
            await _player.stop().timeout(const Duration(seconds: 2));
          } catch (_) {
            throw const JellyfinApiException('无法安全结束本机色调映射，请返回后重开。');
          }
          if (current() && !await profile.restore()) {
            throw const JellyfinApiException('无法安全切回普通播放，请返回后重开。');
          }
        }
        if (current()) setState(() => _sdrPending = false);
      }
    }
  }

  MobilePictureQuality? _picture;
  Timer? _pictureExtentDebounce;
  StreamSubscription<VideoParams>? _pausedTextureSizeStream;
  static const _textureChannel =
      MethodChannel('com.alexmercerind/media_kit_video');

  bool get _nativeFilteredPicture =>
      _mpvPqReady || (_nativeActive && _dolbyQualityReady && !_nativeFailed &&
      _dolbyQuality?.filtersEnabled == true);

  bool get _pictureCurrent =>
      mounted &&
      _canUseTools &&
      !_background &&
      !_dolbyVisible &&
      (_nativeFilteredPicture || (!_nativeVisible && _video != null)) &&
      _playback.native != null &&
      !(_pip?.blocksAutoplay ?? false) &&
      !widget.hdr10Trial;

  MobilePictureSize? _originalTextureSize() {
    final params = _player.state.videoParams;
    var width = params.dw ?? params.w ?? 0;
    var height = params.dh ?? params.h ?? 0;
    if (((params.rotate ?? 0) % 180).abs() == 90) {
      (width, height) = (height, width);
    }
    return width > 0 && height > 0 ? (width: width, height: height) : null;
  }

  MobilePictureSize? _desiredTextureSize() {
    final surface = _playbackSurface;
    final original = _originalTextureSize();
    if (surface == null || !surface.mounted || original == null) return null;
    final box = surface.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final dpr = MediaQuery.devicePixelRatioOf(surface);
    final target = mobilePictureFit(
      width: box.size.width * dpr,
      height: box.size.height * dpr,
      aspect: original.width / original.height,
    );
    if (target == null) return null;
    // Rounding and subpixel letterboxing should not invalidate the Surface.
    if ((target.width - original.width).abs() <= 2 &&
        (target.height - original.height).abs() <= 2) {
      return original;
    }
    return target;
  }

  void _resumeTextureSizing() {
    final subscription = _pausedTextureSizeStream;
    _pausedTextureSizeStream = null;
    subscription?.resume();
  }

  Future<bool> _resizePictureTexture(MobilePictureSize size) async {
    final controller = _video;
    if (!_pictureCurrent || controller == null) return false;
    final platform = await controller.platform.future;
    if (!_pictureCurrent ||
        platform is! AndroidVideoController ||
        !identical(controller, _video)) {
      return false;
    }
    final original = _originalTextureSize();
    final live = controller.rect.value;
    bool matches(Rect? rect) =>
        rect?.width.round() == size.width &&
        rect?.height.round() == size.height;
    if (matches(live) && original == size) {
      _resumeTextureSizing();
      return true;
    }
    if (_pausedTextureSizeStream == null) {
      final subscription = platform.videoParamsSubscription;
      if (subscription == null) return false;
      subscription.pause();
      _pausedTextureSizeStream = subscription;
    }
    final handle = await _playback.primary.handle;
    if (!_pictureCurrent || !identical(controller, _video)) return false;
    if (!matches(live)) {
      await _textureChannel
          .invokeMethod<void>('VideoOutputManager.SetSurfaceSize', {
        'handle': handle.toString(),
        'width': size.width.toString(),
        'height': size.height.toString()
      }).timeout(const Duration(milliseconds: 900));
    }
    final native = _playback.native;
    if (native == null) return false;
    for (var attempt = 0; attempt < 20 && _pictureCurrent; attempt++) {
      if (matches(controller.rect.value)) {
        // The plugin recreates only its WID and keeps the player's source.
        // Confirm mpv has also rebound to the requested geometry.
        final observed = await native
            .getProperty('options/android-surface-size',
                waitForInitialization: false)
            .timeout(const Duration(milliseconds: 350));
        if (observed.trim() == '${size.width}x${size.height}') {
          if (original == size) _resumeTextureSizing();
          return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    return false;
  }

  MobilePictureQuality? _pictureTuning() {
    final native = _playback.native;
    if (!_pictureCurrent || native == null) return null;
    return _picture ??= MobilePictureQuality(
      current: () => _pictureCurrent && identical(_playback.native, native),
      read: (key) => native
          .getProperty(key, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450)),
      write: (key, value) => native
          .setProperty(key, value, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450)),
      originalSize: _originalTextureSize,
      targetSize: _desiredTextureSize,
      resize: _resizePictureTexture,
      renderer: _nativeFilteredPicture && !_mpvPqReady ? 'libmpv' : 'gpu',
      resizeTexture: !_nativeFilteredPicture,
    );
  }

  @override
  void didChangeMetrics() {
    if (_picture?.alignsTexture != true) return;
    _pictureExtentDebounce?.cancel();
    _pictureExtentDebounce = Timer(const Duration(milliseconds: 300), () {
      if (_pictureCurrent) unawaited(_picture?.updateViewport());
    });
  }

  double get _nativeAspect {
    final params = _player.state.videoParams;
    final track = _plan?.videoTrack;
    final w = params.dw ?? params.w ?? track?.width ?? 16;
    final h = params.dh ?? params.h ?? track?.height ?? 9;
    final a = params.aspect ?? (w > 0 && h > 0 ? w / h : 16 / 9);
    final aspect = ((params.rotate ?? 0) % 180).abs() == 90 ? 1 / a : a;
    return aspect.isFinite && aspect > 0
        ? aspect.clamp(.24, 5.0).toDouble()
        : 16 / 9;
  }

  void _nativeViewReady(MethodChannel channel) {
    final pending = _nativeSurface;
    if (pending != null && !pending.isCompleted) pending.complete(channel);
  }

  Future<bool> _tryNative(
      MobileVideoSource source, NativePlayer engine, bool restoreTracks,
      {bool pq = false, bool manualSoftware = false}) async {
    _nativeFailed = false;
    _nativeNetworkFailure = false;
    _nativeSurface = Completer<MethodChannel?>();
    setState(() {
      _nativeViewGeneration++;
      _nativeVisible = true;
    });
    final channel = await _nativeSurface!.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => null,
    );
    if (channel == null || !_nativeCurrent || _background) return false;
    final session = MobileNativeHdrSession(
      bridge: channel,
      pq: pq,
      manualSoftware: manualSoftware,
      pictureOptions: pq
          ? [for (final option in MobilePicturePreset.balanced.options.entries)
              (option.key.option, option.value)]
          : const [],
      codec: mobileHdrCodec(source.plan.videoTrack!) ?? 'hevc',
      read: (key) => engine
          .getProperty(key, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450)),
      write: (key, value) =>
          engine.setProperty(key, value, waitForInitialization: false),
      stop: _player.stop,
      current: () => _nativeCurrent,
      decodedFrame: () => (_player.state.videoParams.w ?? 0) > 0,
      onLost: _nativeLost,
    );
    _nativeHdr = session;
    final ready = await session.start(() async {
      _openingFile = _openCurrentFile(source, startPaused: restoreTracks);
      await _openingFile;
      if (restoreTracks && _nativeCurrent) {
        await _restoreEpisodeTracks();
        if (_nativeCurrent && !_background) await _player.play();
      }
    });
    if (!_nativeCurrent || !ready) return false;
    setState(() {
      _nativeActive = true;
      _hasShownInitialPicture = true;
    });
    return true;
  }

  void _nativeLost() {
    if (!mounted || _leaving || !_nativeVisible) return;
    _nativeFailed = true;
    if (!_nativeActive) return; // Startup will fall back in its own sequence.
    if (widget.videoOutput != null || _mpvPqRequested) {
      unawaited(_player.pause().catchError((Object _) {}));
      setState(() => _error = '原生显示窗口已断开，请返回后重开。');
      return;
    }
    if (_background || (_pip?.blocksAutoplay ?? false)) {
      _waitingToReplaceNative = true;
      if (_pip?.blocksAutoplay == true) {
        // If Android really destroys the HDR surface, don't leave audio
        // running under a black small window or silently replace its output.
        unawaited(_player.pause().catchError((Object _) {}));
      }
      return;
    }
    _nativeFallback ??= _replaceLostNative();
  }

  Future<void> _replaceLostNative({bool keepPaused = false}) async {
    final source = _source;
    if (source == null || _leaving || !mounted) return;
    _waitingToReplaceNative = false;
    final position = _position;
    final resume = !keepPaused && _player.state.playing && !_background;
    final serverSubtitle = _subtitles.external;
    setState(() => _retrying = true);
    _cancelAutoplay();
    try {
      if (!await (_nativeHdr?.detach() ?? Future.value(true))) {
        throw StateError('Surface did not detach');
      }
      if (!mounted || _leaving) return;
      await _prepareTexture();
      if (!mounted || _leaving) return;
      // The exact same Jellyfin source/URL is reused; no server conversion.
      await _openCurrentFile(source, startPaused: true, resumeAt: position);
      if (!mounted || _leaving) return;
      await _restoreEpisodeTracks();
      if (!mounted || _leaving) return;
      setState(() {
        _retrying = false;
        _error = null;
      });
      if (resume && !_background) await _player.play();
      if (serverSubtitle != null && _canUseTools) {
        unawaited(_subtitles
            .useServer(serverSubtitle, widget.api.downloadSubtitle)
            .catchError((Object _) {}));
      }
    } catch (_) {
      if (mounted && !_leaving) {
        setState(() {
          _retrying = false;
          _nativeVisible = false;
          _nativeActive = false;
          _error = '原生显示中断，未能恢复原片。请返回后重开。';
        });
      }
    }
  }

  void _returnToForeground() {
    _background = false;
    _visibility.show();
    unawaited(_dolby?.setForeground(true).catchError((Object _) {}));
    _restoreNativeAfterPip();
  }

  void _restoreNativeAfterPip() {
    if (_waitingToReplaceNative &&
        mounted &&
        !_leaving &&
        !_background &&
        (_pip?.fullSizeVisible ?? true)) {
      _nativeFallback ??= _replaceLostNative(keepPaused: true);
    }
  }

  late final _presentation =
      widget.presentation ?? MobilePlaybackPresentation();

  Future<void> _setVideoFullscreen(bool enabled) {
    if (!mounted || _leaving) return Future<void>.value();
    setState(() => _videoFullscreen = enabled);
    return _presentation.setLandscape(enabled);
  }

  // Keep both engines on the playback route. Back leaves playback; the
  // dedicated fullscreen control only toggles presentation.
  void _toggleVideoFullscreen() {
    unawaited(_setVideoFullscreen(!_videoFullscreen).catchError((Object _) {}));
  }

  late final _subtitles = MobileSubtitleSelection(
    apply: _applyPrimarySubtitle,
    isCurrent: () => _canUseTools,
    applyExternal: (subtitle, text) async {
      if (_media3Subtitles case final media3?) {
        return media3.applyPrimary(subtitle, text);
      }
      await _applyPrimarySubtitle(
          SubtitleTrack.data(text, title: subtitle.label));
      return _canUseTools;
    },
  );
  late final MobileSecondarySubtitle? _secondary = _createSecondary();

  MobileSecondarySubtitle? _createSecondary() {
    final engine = _playback.native;
    if (engine == null) return null;
    const timeout = Duration(milliseconds: 600);
    return MobileSecondarySubtitle(
      current: () => _canUseTools && _originalTimeline,
      available: () => _player.state.tracks.subtitle,
      positions: _player.stream.position,
      read: (key) => engine
          .getProperty(key, waitForInitialization: false)
          .timeout(timeout),
      write: (key, value) => engine
          .setProperty(key, value, waitForInitialization: false)
          .timeout(timeout),
      observe: (key, listener) => engine
          .observeProperty(key, listener, waitForInitialization: false)
          .timeout(timeout),
    );
  }

  Future<void> _applyPrimarySubtitle(SubtitleTrack track) async {
    if (!_playback.usingAlternate) await _secondary?.resetBeforePrimaryChange();
    if (_canUseTools) {
      _media3Subtitles?.clearPrimaryLocal();
      await _player.setSubtitleTrack(track);
    }
  }

  late final _report = VideoPlaybackReporting(
    PlaybackReporter(widget.api),
    onSyncStatus: (_) {},
    canSend: () => widget.api.token != null,
  );
  late StreamSubscription<String> _errors;
  late StreamSubscription<bool> _playing;
  late StreamSubscription<PlayerLog> _decoderLogs;
  late StreamSubscription<VideoParams> _decodedFrames;
  final _startupRecovery = MobileStartupRecovery();
  final _startupClock = Stopwatch();
  Timer? _retryDelay, _retryDeadline;
  Future<void>? _openingFile;
  bool _retrying = false, _openingSoftware = false;
  bool _hardwareWasActive = false;
  bool _readingActualDecoder = false;
  bool _autoSoftAttempted = false;
  bool _nativeVideoDecodeFailure = false;
  MobileDecoderChoice? _actualDecoder;
  Duration? _decodeResumeAnchor;
  ExternalSubtitle? _restoreAfterSoftware;
  MobileSoftwareVideo _softwareCaps = const MobileSoftwareVideo.disabled();
  bool _decoderErrorShown = false, _networkErrorShown = false;
  late MobileEpisodeTracks _episodeTracks = widget.episodeTracks;
  BuildContext? _playbackSurface;
  JellyfinItem? _nextEpisode;
  Timer? _nextTimer;
  int _nextSeconds = MobileEpisodeAutoplay.countdown, _nextEpoch = 0;
  bool _advancing = false, _handledEof = false;

  late StreamSubscription<bool> _networkBuffering, _networkCompleted;
  late StreamSubscription<Duration> _networkPosition;
  bool _rangeReconnect = false, _waitingForConnection = false;
  bool _connectionTakingLong = false;
  Timer? _networkWaitDeadline;
  Duration _networkWaitFrom = Duration.zero;

  MobileVideoSource? _source;
  MobileVideoCache _videoCache = MobileVideoCache.disabled;
  PlaybackPlan? get _plan => _source?.plan;
  String get _reportMethod => _source?.reportMethod ?? 'DirectPlay';
  List<VideoSegment> _segments = const [];
  Future<TrickplayPreviewSource?>? _trickplay;

  // Only the direct file timeline can safely reuse original chapter/segment times.
  bool get _originalTimeline => _source?.canUseOriginalTimelineFeatures == true;
  String get _deliveryLabel => _source?.delivery.label ?? '未确认';
  Timer? _heartbeat;
  final _outputBadge = MobileOutputBadgeController(waitForPicture: true);
  MobileVideoSource? _badgePictureSource;
  MobileVideoSource? _pendingBadgePictureSource;
  final _outputPoll = Stopwatch()..start();
  bool _readingOutput = false;

  bool get _outputHasPicture =>
      mounted &&
      !_disposeStarted &&
      !_leaving &&
      !_background &&
      _opened &&
      _hasShownInitialPicture &&
      !_awaitingFirstFrame &&
      !_sdrPending &&
      !_retrying &&
      !_waitingForConnection &&
      !_media3Recovering &&
      !(_nativeVisible && _nativeFailed) &&
      _error == null;

  bool get _outputCanBeObserved => _outputHasPicture &&
      _badgePictureSource != null && identical(_badgePictureSource, _source);

  // Sample output only after the rendered-frame signal has cleared the startup
  // cover and Flutter has committed the video view. Metadata alone cannot arm it.
  Future<void> _armOutputBadgeAfterPicture(MobileVideoSource source) async {
    _pendingBadgePictureSource = source;
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    if (!identical(_pendingBadgePictureSource, source)) return;
    _pendingBadgePictureSource = null;
    if (!_outputHasPicture || !identical(_source, source)) return;
    _outputBadge.picturePresented();
    setState(() => _badgePictureSource = source);
    _observePlaybackOutput();
  }

  void _observePlaybackOutput() {
    if (!_outputCanBeObserved) {
      final source = _source;
      if (_outputHasPicture && source != null &&
          !identical(_pendingBadgePictureSource, source)) {
        unawaited(_armOutputBadgeAfterPicture(source));
      }
      return;
    }
    if (_sdrVerified && _outputCanBeObserved) {
      _outputBadge.observe(MobileOutputSignal.sdr);
      return;
    }
    if (!_outputCanBeObserved || _readingOutput) return;
    if (_mpvPqReady || _dolbyQualityReady && !_nativeFailed) {
      _outputBadge.observe(MobileOutputSignal.fromTransfer(
        _mpvPqReady ? 'pq' : _dolbyQuality?.outputTransfer,
      ));
      return;
    }
    final alternate = _dolby;
    if (_dolbyReady && alternate != null) {
      _outputBadge.observe(MobileOutputSignal.fromTransfer(
        alternate.outputTransfer,
        nativeDolby: alternate.dolbyDecoderConfirmed &&
            !alternate.hdr10BaseConfirmed,
      ));
      return;
    }
    if (_outputPoll.elapsed < const Duration(milliseconds: 900)) return;
    _outputPoll.reset();
    unawaited(_readMpvPlaybackOutput());
  }

  Future<void> _readMpvPlaybackOutput() async {
    final player = _playback.native;
    final source = _source;
    final directSurface = _nativeActive && !_nativeFailed;
    if (player == null) return;
    _readingOutput = true;
    try {
      // Only the proven hardware-direct surface bypasses mpv's renderer.
      // For the texture path, its post-filter input is NOT its output.
      final key = directSurface
          ? 'video-out-params/gamma'
          : 'video-target-params/gamma';
      final transfer = await player
          .getProperty(key, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 400));
      if (!_outputCanBeObserved ||
          !identical(source, _source) ||
          _dolbyReady ||
          _sdrPending ||
          _sdrVerified ||
          directSurface != (_nativeActive && !_nativeFailed)) {
        return;
      }
      _outputBadge.observe(MobileOutputSignal.fromTransfer(transfer));
    } catch (_) {
      // Older or unreporting renderers should not imply HDR or stall playback.
    } finally {
      _readingOutput = false;
    }
  }
  bool _opened = false, _background = false;
  bool _firstTextureFrame = false;
  bool _hasShownInitialPicture = false;
  Timer? _initialPlaybackDeadline;
  static const _noFirstFrame = '播放器未收到视频画面。请返回后重试，或切换播放策略。';

  bool get _audioOnly => _source?.audioOnly == true;

  bool get _awaitingFirstFrame =>
      !_audioOnly && !_firstTextureFrame && !_nativeActive && !_dolbyReady && !_sdrVerified;

  bool get _startingPlayback => !_opened || _awaitingFirstFrame || _sdrPending;

  String? _error;
  Future<void>? _exitReport;
  bool get _leaving => _exitReport != null;
  MobileVideoPip? _pip;
  bool _pipSupported = false;
  AndroidVideoGestureLevels? _gestureLevels;
  bool get _gesturesCurrent =>
      _canUseTools && !_background && !(_pip?.blocksAutoplay ?? false);

  Future<void> _probePip() async {
    final pip = _pip;
    if (pip != null && await pip.supported() && mounted && !_leaving) {
      setState(() => _pipSupported = true);
    }
  }

  MobilePipRenderPath get _pipPath => _dolbyVisible
      ? MobilePipRenderPath.media3
      : _nativeVisible
          ? MobilePipRenderPath.nativeHdr
          : MobilePipRenderPath.texture;

  bool get _pipPlaying =>
      _player.state.playing ||
      (_player.state.buffering && _playback.requestedPlaying);

  bool get _canEnterPip =>
      _pipSupported &&
      !_dolbyQualityAttempt &&
      mobilePipCanEnter(
        path: _pipPath,
        ready: _canUseTools && !widget.hdr10Trial,
        textureDecoded: _sdrVerified || _startupRecovery.decoded,
        nativeVerified: _nativeActive && !_nativeFailed,
        media3Verified: _dolbyReady && (_dolby?.dolbyDecoderConfirmed == true ||
            _dolby?.hdr10BaseConfirmed == true || _dolby?.hdr10PlusConfirmed == true),
        recovering: _retrying ||
            _sdrPending ||
            _startupRecovery.pending ||
            _media3Recovering ||
            _waitingForConnection,
        completed: _player.state.completed,
        background: _background,
      );

  Future<void> _enterPip(BuildContext surface) async {
    final pip = _pip;
    if (pip == null || pip.blocksAutoplay || !_canEnterPip) return;
    final path = _pipPath;
    final params = _player.state.videoParams;
    final width = params.dw ?? params.w ?? 0;
    final height = params.dh ?? params.h ?? 0;
    var aspect =
        params.aspect ?? (width > 0 && height > 0 ? width / height : 16 / 9);
    if (!aspect.isFinite || aspect <= 0) aspect = 16 / 9;
    if (((params.rotate ?? 0) % 180).abs() == 90) aspect = 1 / aspect;
    _cancelAutoplay();
    unawaited(_gestureLevels?.restore());
    final entered = await pip.enter(
      aspect: aspect,
      playing: _pipPlaying,
      prepare: () async {
        await WidgetsBinding.instance.endOfFrame;
        if (path == MobilePipRenderPath.nativeHdr &&
            !await (_nativeHdr?.hasLiveSurface() ?? Future.value(false))) {
          throw StateError('HDR surface unavailable');
        }
      },
      current: () =>
          _canEnterPip &&
          _pipPath == path &&
          surface.mounted &&
          ModalRoute.of(surface)?.isCurrent == true,
    );
    if (!entered && mounted && !_leaving && !_background && surface.mounted) {
      ScaffoldMessenger.maybeOf(surface)?.showSnackBar(const SnackBar(
        content: Text('未能打开画中画，请检查系统是否允许此应用使用小窗。'),
      ));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.hdr10Trial) {
      _videoFullscreen = widget.startFullscreen;
      if (_videoFullscreen) unawaited(_presentation.setLandscape(true));
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        _gestureLevels =
            AndroidVideoGestureLevels(current: () => _gesturesCurrent);
      }
      _pip = MobileVideoPip(
        onBackground: _pauseInBackground,
        onVisible: _returnToForeground,
        onFullSize: _restoreNativeAfterPip,
        onCommand: (play) {
          if (_canUseTools &&
              !_background &&
              !(_nativeVisible && _nativeFailed)) {
            unawaited(
                (play ? _playback.playFromUser() : _playback.pauseFromUser())
                    .catchError((Object _) {}));
          }
        },
      );
      unawaited(_probePip());
    }
    _observePlayer();
    unawaited(_open());
  }

  void _observePlayer() {
    _decoderLogs = _player.stream.log.listen(_onDecoderLog);
    _decodedFrames = _player.stream.videoParams.listen(_onVideoParams);
    _errors = _player.stream.error.listen(_onPlayerError);
    _networkBuffering = _player.stream.buffering.listen((buffering) {
      unawaited(_pip?.playingChanged(_pipPlaying));
      if (mounted && !_leaving && (_waitingForConnection || _dolbyReady)) {
        setState(() {});
      }
    });
    _networkPosition = _player.stream.position.listen((position) {
      _observePlaybackOutput();
      if (_actualDecoder == null) unawaited(_refreshActualDecoder());
      if (mounted &&
          !_leaving &&
          _waitingForConnection &&
          !_player.state.buffering &&
          position > _networkWaitFrom + const Duration(milliseconds: 350)) {
        _clearConnectionWait();
      }
    });
    _networkCompleted = _player.stream.completed.listen((completed) {
      if (!mounted ||
          _leaving ||
          _retrying ||
          _startupRecovery.pending ||
          _media3Recovering) {
        return;
      }
      if (!completed) {
        _handledEof = false;
        _cancelAutoplay();
        return;
      }
      if (_handledEof) return;
      _handledEof = true;
      if (_waitingForConnection) {
        final truncated = MobileNetworkRecovery.prematureEnd(
            _player.state.position, _player.state.duration);
        _clearConnectionWait(failed: truncated);
        return;
      }
      unawaited(_offerNextEpisode());
    });

    _playing = _player.stream.playing.listen((playing) {
      if (_leaving) return;
      unawaited(_pip?.playingChanged(_pipPlaying));
      if (playing && _nextEpisode != null) _cancelAutoplay();
      if (playing && _background) unawaited(_player.pause());
      final plan = _plan;
      if (widget.hdr10Trial || plan == null || !_opened || _retrying) return;
      if (playing && !_background) {
        _report.begin(plan,
            position: _position, paused: false, playMethod: _reportMethod);
      }
      _report.progress(position: _position, paused: _pausedForReport);
    });
  }

  Future<void> _cancelPlayerObservers() async {
    await Future.wait([
      _errors.cancel(),
      _decoderLogs.cancel(),
      _networkBuffering.cancel(),
      _networkCompleted.cancel(),
      _networkPosition.cancel(),
      _decodedFrames.cancel(),
      _playing.cancel(),
    ]);
  }

  bool get _eligibleForStartupRecovery {
    if (widget.videoOutput != null) return false;
    final source = _source;
    return !widget.hdr10Trial &&
        source?.softwareDecode != true &&
        source?.canUseOriginalTimelineFeatures == true &&
        source?.plan.videoTrack != null &&
        !source!.plan.tracks
            .any((track) => track.type == 'Video' && track.isHdr);
  }

  bool _tryAutomaticSoftware({String? edition}) {
    if (widget.videoOutput == null || widget.hdr10Trial ||
        widget.decoderChoice != MobileDecoderChoice.hardware ||
        _autoSoftAttempted || _advancing || _leaving || _background || !mounted) {
      return false;
    }
    _autoSoftAttempted = true;
    unawaited(_changeDecoder(MobileDecoderChoice.software, edition: edition));
    return true;
  }

  void _onDecoderLog(PlayerLog log) {
    if (widget.videoOutput != null && widget.decoderChoice == MobileDecoderChoice.hardware &&
        (log.prefix == 'vd' || log.prefix.startsWith('vd/') ||
          log.prefix.startsWith('ffmpeg/video') || log.prefix == 'mediacodec') &&
        (log.level == 'error' || log.level == 'warn') &&
        MobileStartupRecovery.looksLikeHardwareFailure(log.text)) {
      _nativeVideoDecodeFailure = true;
    }
    if (MobileNetworkRecovery.engineRetry(log.prefix, log.text)) {
      _beginConnectionWait();
    }

    if (!mounted ||
        _leaving ||
        _background ||
        _networkErrorShown ||
        !_eligibleForStartupRecovery ||
        !_startupClock.isRunning ||
        _startupClock.elapsed > const Duration(seconds: 20)) {
      return;
    }
    if (!_startupRecovery.observeLog(
        prefix: log.prefix, level: log.level, text: log.text)) {
      return;
    }
    setState(() {
      _decoderErrorShown = false;
      _error = null;
    });
    _retryDelay = Timer(const Duration(milliseconds: 1250),
        () => unawaited(_retrySameOriginalInSoftware()));
  }

  void _onPlayerError(String message) {
    if (!mounted || _leaving) return;
    if (_sdrPending) {
      _sdrNetworkFailure |= MobileStartupRecovery.networkFailure(message);
      return;
    }
    if (_dolbyReady && message == mobileDolbyAudioError) {
      // Keep playback controls usable so another embedded track can be selected.
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text(mobileDolbyAudioError)));
      return;
    }
    if (_nativeVisible && !_nativeActive && _nativeOpening != null) {
      final networkFailure = MobileStartupRecovery.networkFailure(message);
      _nativeNetworkFailure |= networkFailure;
      if (!_dolbyQualityAttempt ||
          MobileDolbyQuality.abortOnPlayerError(networkFailure: networkFailure)) {
        _nativeFailed = true;
      }
      return;
    }
    if (MobileNetworkRecovery.transientFailure(message) &&
        _beginConnectionWait()) {
      return;
    }
    final wasWaitingForConnection = _waitingForConnection;
    if (wasWaitingForConnection) _clearConnectionWait();

    final network = MobileStartupRecovery.networkFailure(message);
    if (!network && _opened &&
        (_dolby?.videoDecoderFailed == true ||
          (_actualDecoder == MobileDecoderChoice.hardware &&
           MobileStartupRecovery.looksLikeHardwareFailure(message))) &&
        _tryAutomaticSoftware()) {
      return;
    }
    if (_nativeActive &&
        !network &&
        MobileStartupRecovery.looksLikeHardwareFailure(message)) {
      _nativeLost();
      return;
    }
    if (!network &&
        _opened &&
        !_background &&
        !_networkErrorShown &&
        !wasWaitingForConnection &&
        _hardwareWasActive &&
        _eligibleForStartupRecovery &&
        _softwareCaps.allows(_plan!.videoTrack!) &&
        _startupRecovery.observeRuntimeError(message)) {
      unawaited(_armRuntimeRecovery(_player.state.position));
      return;
    }
    if (_startupRecovery.pending || _retrying) {
      if (!network) return;
      _retryDelay?.cancel();
      _retryDeadline?.cancel();
      _startupRecovery.cancelPending();
    }
    setState(() {
      _retrying = false;
      _networkErrorShown = network;
      _decoderErrorShown =
          MobileStartupRecovery.looksLikeHardwareFailure(message);
      _error = network ? '无法读取视频，请检查服务器连接或登录状态。' : '无法播放当前片源，请尝试其他影片或播放策略。';
    });
  }

  bool _beginConnectionWait() {
    if (!mounted ||
        _leaving ||
        _background ||
        !_rangeReconnect ||
        !_opened ||
        !_startupRecovery.decoded ||
        _retrying) {
      return false;
    }
    if (_waitingForConnection) return true;
    setState(() {
      _networkWaitFrom = _player.state.position;
      _waitingForConnection = true;
      _connectionTakingLong = false;
      _networkErrorShown = false;
      _error = null;
    });
    _networkWaitDeadline = Timer(
      MobileNetworkRecovery.maxLocalWait,
      () {
        if (mounted && !_leaving && _waitingForConnection) {
          setState(() => _connectionTakingLong = true);
        }
      },
    );
    return true;
  }

  void _clearConnectionWait({bool failed = false}) {
    _networkWaitDeadline?.cancel();
    if (!mounted || _leaving || !_waitingForConnection) return;
    setState(() {
      _waitingForConnection = false;
      _connectionTakingLong = false;
      if (failed) {
        _networkErrorShown = true;
        _error = '连接没有恢复，请检查网络后重新播放。';
      }
    });
  }

  void _onVideoParams(VideoParams params) {
    if (!mounted ||
        _leaving ||
        (params.w ?? 0) <= 0 ||
        (params.h ?? 0) <= 0 ||
        (_retrying && !_openingSoftware)) {
      return;
    }
    // A format event isn't proof that frames have advanced after a mid-film error.
    if (_startupRecovery.runtime && !_openingSoftware) return;
    final firstFrame = !_startupRecovery.decoded;
    if (firstFrame) unawaited(_readLiveHardwareDecoder());
    final waited = _startupRecovery.pending;
    _startupRecovery.decodedFrame();
    _retryDelay?.cancel();
    _retryDeadline?.cancel();
    if (!_retrying && !_decoderErrorShown && !waited) {
      if (firstFrame && _pipSupported) setState(() {});
      return;
    }
    setState(() {
      _retrying = false;
      _decoderErrorShown = false;
      _error = null;
    });
    if (_openingSoftware) {
      _openingSoftware = false;
      _decodeResumeAnchor = null;
      final external = _restoreAfterSoftware;
      _restoreAfterSoftware = null;
      if (external != null && _canUseTools) {
        unawaited(_subtitles
            .useServer(external, widget.api.downloadSubtitle)
            .catchError((Object _) {}));
      }
    }
    final plan = _plan;
    if (!widget.hdr10Trial &&
        plan != null &&
        _opened &&
        !_background &&
        _player.state.playing) {
      _report.begin(plan,
          position: _position, paused: false, playMethod: _reportMethod);
    }
  }

  Future<String?> _rendererFrameSignature() async {
    final native = _playback.native;
    if (native == null) return null;
    try {
      final result = (await native
              .getProperty('vo-passes', waitForInitialization: false)
              .timeout(const Duration(milliseconds: 350)))
          .trim();
      // No pass timing evidence on some VO implementations. An absent value
      // must not be mistaken for successful picture output.
      return result.length > 10 &&
              result.contains('"fresh"') &&
              result.contains('"last"')
          ? result
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _armRuntimeRecovery(Duration failedAt) async {
    final renderSignature = await _rendererFrameSignature();
    if (!mounted || _leaving || _background || !_startupRecovery.runtime) {
      return;
    }
    _retryDelay = Timer(
        const Duration(milliseconds: 800),
        () => unawaited(_retrySameOriginalInSoftware(
            failedAt: failedAt, failedRenderSignature: renderSignature)));
  }

  Future<void> _refreshActualDecoder() async {
    if (!_outputHasPicture || _readingActualDecoder) return;
    final source = _source;
    final alternate = _dolbyReady ? _dolby : null;
    final native = _playback.native;
    _readingActualDecoder = true;
    try {
      final actual = alternate != null
          ? switch (alternate.actualVideoHardware) {
              true => MobileDecoderChoice.hardware,
              false => MobileDecoderChoice.software,
              null => null,
            }
          : native == null ? null : switch ((await native
              .getProperty('hwdec-current', waitForInitialization: false)
              .timeout(const Duration(milliseconds: 450))).trim().toLowerCase()) {
              'mediacodec' || 'mediacodec-copy' => MobileDecoderChoice.hardware,
              'no' => MobileDecoderChoice.software,
              _ => null,
            };
      if (_outputHasPicture && identical(source, _source) &&
          identical(native, _playback.native) &&
          identical(alternate, _dolbyReady ? _dolby : null) &&
          actual != null && actual != _actualDecoder) {
        setState(() => _actualDecoder = actual);
      }
    } catch (_) {
      // No evidence means neither button is highlighted.
    } finally {
      _readingActualDecoder = false;
    }
  }

  Future<void> _readLiveHardwareDecoder() async {
    final native = _playback.native;
    if (native == null || !_eligibleForStartupRecovery) return;
    try {
      final value = (await native
              .getProperty(
                'hwdec-current',
                waitForInitialization: false,
              )
              .timeout(const Duration(milliseconds: 450)))
          .trim()
          .toLowerCase();
      if (mounted &&
          !_leaving &&
          identical(native, _playback.native) &&
          value.startsWith('mediacodec')) {
        _hardwareWasActive = true;
      }
    } catch (_) {
      // The decoder may be unreported; don't infer an active hardware path.
    }
  }

  Future<void> _openCurrentFile(MobileVideoSource source,
      {bool startPaused = false, Duration? resumeAt,
       MobileLanReadTrace? lanTrace}) async {
    final media = await MobileLanMedia.resolveVideo(widget.api, source.url,
        trace: lanTrace);
    if (!mounted || _leaving) return;
    if (_playback.native case final native?) {
      if (media.relay) await protectLanMpv(native, hls: media.hls);
      _mpvDirectAudio ??= MobileMpvDirectAudio(
        read: (key) => native
            .getProperty(key, waitForInitialization: false)
            .timeout(const Duration(milliseconds: 450)),
        write: (key, value) => native
            .setProperty(key, value, waitForInitialization: false)
            .timeout(const Duration(milliseconds: 450)),
      );
      await _mpvDirectAudio!.clear();
    }
    if (!mounted || _leaving) return;
    await _playback.openSource(
      url: media.url,
      start: resumeAt ?? source.engineStart,
      headers: media.headers,
      dolbyProfile: source.hdrRoute?.output.dolbyProfile,
      hdr10Base: source.hdrRoute?.media3Hdr10Base == true,
      p7Hdr10Base: _media3P7Base && source.hdrRoute?.source == MobileHdrSourceKind.dv7 &&
          source.hdrRoute?.output == MobileHdrFormat.hdr10 &&
          source.hdrRoute?.baseLayer == true && source.hdrRoute?.toneMapToSdr != true,
      hdr10PlusCodec: source.hdrRoute?.output == MobileHdrFormat.hdr10Plus &&
              source.hdrRoute?.baseLayer == true && source.plan.videoTrack != null
          ? mobileHdrCodec(source.plan.videoTrack!) : null,
      diagnoseVc1: source.plan.videoTrack?.codec?.trim().toLowerCase() == 'vc1',
      lanRelay: media.relay,
      play: !_background && !startPaused,
    );
  }

  Future<void> _retrySameOriginalInSoftware(
      {Duration? failedAt, String? failedRenderSignature}) async {
    final source = _source;
    final native = _playback.native;
    bool current() =>
        mounted &&
        !_leaving &&
        !_background &&
        identical(source, _source) &&
        _eligibleForStartupRecovery;
    if (source == null ||
        native == null ||
        !current() ||
        !_startupRecovery.pending) {
      _startupRecovery.cancelPending();
      return;
    }
    try {
      await _openingFile?.catchError((Object _) {});
      if (!current() || !_startupRecovery.pending) return;
      final runtime = _startupRecovery.runtime && failedAt != null;
      final decodedWidth = int.tryParse((await native.getProperty(
            'video-out-params/w',
            waitForInitialization: false,
          ))
              .trim()) ??
          0;
      if (!current() || !_startupRecovery.pending) return;
      final currentRender = runtime && failedRenderSignature != null
          ? await _rendererFrameSignature()
          : null;
      if (!current() || !_startupRecovery.pending) return;
      final framesResumed = runtime &&
          currentRender != null &&
          currentRender != failedRenderSignature &&
          _player.state.position > failedAt + const Duration(milliseconds: 250);
      if ((!runtime && decodedWidth > 0) || framesResumed) {
        setState(_startupRecovery.decodedFrame);
        return;
      }
      final waitingForNetworkCache = (await native.getProperty(
            'paused-for-cache',
            waitForInitialization: false,
          ))
              .trim() ==
          'yes';
      if (!current() || !_startupRecovery.pending) return;
      if (waitingForNetworkCache) {
        setState(_startupRecovery.cancelPending);
        return;
      }
      final configured = (await native.getProperty(
        'options/hwdec',
        waitForInitialization: false,
      ))
          .trim();
      final wasPaused = runtime &&
          (await native.getProperty('pause', waitForInitialization: false))
                  .trim() ==
              'yes';
      if (!current() || !_startupRecovery.takeRetry()) return;
      if (configured.isEmpty || configured == 'no') {
        _recoveryFailed();
        return;
      }
      final restartAt = runtime ? failedAt : null;
      _decodeResumeAnchor = restartAt ?? source.resume;
      _restoreAfterSoftware = _subtitles.external;
      _cancelAutoplay();
      setState(() {
        _retrying = true;
        _error = null;
      });
      // This player's setting is not persisted or shared. The same
      // negotiated source and resume point are used, with no server renegotiation.
      final started = await MobileStartupRecovery.restartSameOriginal(
        source: source,
        stillCurrent: () => current() && _retrying,
        stop: _player.stop,
        selectSoftwareAndReadBack: () async {
          await native.setProperty('options/hwdec', 'no',
              waitForInitialization: false);
          return (await native.getProperty(
                'options/hwdec',
                waitForInitialization: false,
              ))
                  .trim() ==
              'no';
        },
        reopen: (same) async {
          _openingSoftware = true;
          final keepTracks = !_episodeTracks.empty;
          await _openCurrentFile(same,
              startPaused: keepTracks || wasPaused, resumeAt: restartAt);
          if (keepTracks && current()) {
            await _restoreEpisodeTracks();
            if (current() && !wasPaused) await _player.play();
          }
        },
      );
      if (!started) {
        if (mounted && !_leaving && _retrying) _recoveryFailed();
        return;
      }
      if (mounted && !_leaving && _retrying) {
        _retryDeadline = Timer(const Duration(seconds: 10), _recoveryFailed);
      }
    } catch (_) {
      if (mounted && !_leaving && !_networkErrorShown) _recoveryFailed();
    }
  }

  void _recoveryFailed() {
    if (!mounted || _leaving) return;
    _startupRecovery.cancelPending();
    setState(() {
      _retrying = false;
      // A late actual frame can still clear this startup-only notice.
      _decoderErrorShown = true;
      _error = '原片切换解码后仍未恢复。可换一个片源版本，或试用原画优先。';
    });
  }

  Duration get _position {
    final anchored = _decodeResumeAnchor;
    if (anchored != null) return anchored;
    final position = _player.state.position;
    // The engine may initially report zero while the resume seek is loading.
    if (_player.state.duration <= Duration.zero && position == Duration.zero) {
      return _source?.resume ?? Duration.zero;
    }
    return _source?.reportPosition(position) ?? position;
  }

  bool get _pausedForReport =>
      _background ||
      !_playback.requestedPlaying ||
      _player.state.completed ||
      _error != null ||
      (!_player.state.playing &&
          !_player.state.buffering &&
          !_waitingForConnection &&
          !_media3Recovering);

  Future<void> _openConfiguredOutput(MobileVideoOutputSettings settings) async {
    final software = widget.decoderChoice == MobileDecoderChoice.software;
    // Quality mode negotiates against mpv, not against Media3's audio decoders.
    final filterWithMpv = _vidzerRouting && settings.pictureProcessing;
    final media3Software = software && !settings.pictureProcessing;
    final mpvSoftware = software && settings.pictureProcessing;
    final preferMedia3 = media3Software || (!software && !filterWithMpv);
    final (audio, availableSoftware, media3TrueHd, vidzerSoftware) = await (
      preferMedia3
          ? MobileAudioCapabilities.probeMedia3()
          : MobileAudioCapabilities.probe(_playback.primary),
      media3Software
          ? MobileSoftwareVideo.probeMedia3()
          : mpvSoftware
              ? MobileSoftwareVideo.probe(_playback.primary, manual: true)
              : Future.value(const MobileSoftwareVideo.disabled()),
      preferMedia3
          ? MobileAudioCapabilities.media3HasTrueHd()
          : Future.value(false),
      _vidzerRouting && !mpvSoftware
          ? MobileSoftwareVideo.probe(_playback.primary)
          : Future.value(const MobileSoftwareVideo.disabled()),
    ).wait;
    if (!mounted || _leaving) return;
    // A software attempt may start in Media3, then fall back to libmpv.
    // Negotiate against the union so Media3-only formats and libmpv-only
    // containers can both reach their respective retry path.
    final originalSoftware = media3Software
        ? availableSoftware.withFallback(vidzerSoftware)
        : availableSoftware;
    final mpvDecoders = mpvSoftware ? availableSoftware : vidzerSoftware;
    final hasVidzerAv1Decoder = mpvDecoders.codecs.contains('av1');
    List<PlaybackPlan> metadata = const [];
    Future<MobileVideoSource> original({
      MobileAudioCapabilities? caps,
      String? edition,
      int? audioIndex,
      bool allowNativeDolby = true,
      bool allowDolbyHdr10Plus = true,
      bool forceLocalP5 = false,
    }) => negotiateMobileSource(
      widget.api,
      widget.item,
      mode: MobileSourceMode.originalOnly,
      useFixedOriginalProfile: true,
      audio: caps ?? audio,
      software: originalSoftware,
      allowLocalHdrToneMap: _allowSdrToneMap && !media3Software,
      allowMedia3TrueHd: (caps ?? audio).media3 && media3TrueHd,
      allowNativeDolby: allowNativeDolby && !software && !filterWithMpv && !forceLocalP5,
      allowDolbyHdr10Plus: allowDolbyHdr10Plus && !settings.pictureProcessing,
      processWithMpv: filterWithMpv,
      allowMpvP5: _vidzerRouting && !software,
      manualSoftware: software,
      media3Software: media3Software,
      allowAv1HighSoftware: hasVidzerAv1Decoder,
      media3SoftwareCodecs: media3Software ? availableSoftware.codecs : const {},
      mpvSoftwareCodecs: _vidzerRouting ? mpvDecoders.codecs : const {},
      allowAllOriginalTracks: _vidzerRouting,
      mediaSourceId: edition ?? widget.decoderMediaSourceId,
      audioStreamIndex: audioIndex,
      resumeAt: widget.decoderResume,
      onSourceMetadata: (value) => metadata = value,
    );

    MobileVideoSource? retriedWithAudio;
    Future<bool> chooseAnother(PlaybackPlan plan, MobileAudioCapabilities caps,
        {bool allowNativeDolby = true}) async {
      final chosen = await _chooseCompatibleAudio(plan, caps);
      if (chosen == null || !mounted || _leaving) return false;
      _explicitAudio = chosen;
      retriedWithAudio = await original(caps: caps, edition: plan.mediaSourceId,
          audioIndex: chosen.index, allowNativeDolby: allowNativeDolby);
      return true;
    }

    late MobileVideoSource source;
    try {
      source = await original();
    } on JellyfinApiException catch (error) {
      final plan = metadata.length == 1 ? metadata.single : null;
      final selected = plan == null ? null : audio.selectedTrack(plan);
      final audioIssue = error is MobileAudioOriginalUnsupported ||
          (error is JellyfinNoPlaybackPath && selected != null &&
              await audio.supportsTrack(selected, plan?.container) == false);
      if (!mounted || _leaving) return;
      if (!audioIssue &&
          (error is MobileOriginalUnsupported || error is JellyfinNoPlaybackPath) &&
          _tryAutomaticSoftware(
            edition: plan?.mediaSourceId ?? widget.decoderMediaSourceId,
          )) {
        return;
      }
      if (audioIssue && plan != null && await chooseAnother(plan, audio)) {
        source = retriedWithAudio!;
      } else {
        if (filterWithMpv || !settings.allowServerTranscode || software || plan?.videoTrack == null ||
            (error is! JellyfinNoPlaybackPath &&
                error is! MobileOriginalUnsupported &&
                error is! MobileAudioOriginalUnsupported)) {
          rethrow;
        }
        if (!mounted || _leaving) return;
        if (audioIssue && await _openServerAudioOnly(plan!)) {
          return;
        }
        await _openServerSdr(plan!);
        return;
      }
    }
    if (!mounted || _leaving) return;
    _source = source;
    if (source.audioOnly) {
      await _openAudioOnly(source);
      return;
    }
    if (source.hdrRoute?.output == MobileHdrFormat.hdr10Plus &&
        source.hdrRoute?.baseLayer == true) {
      final ready = await _startDolbyCompatibility(source);
      if (!mounted || _leaving) return;
      if (ready == DolbyStartup.ready) {
        await _finishOpening(source);
        return;
      }
      if (ready == DolbyStartup.network || ready == DolbyStartup.sourceRejected) {
        throw const JellyfinApiException('HDR10+ 兼容底层无法读取原片。');
      }
      source = await original(edition: source.plan.mediaSourceId,
          audioIndex: _explicitAudio?.index ?? source.plan.activeServerAudioIndex,
          allowNativeDolby: false, allowDolbyHdr10Plus: false);
      if (!mounted || _leaving) return;
      _source = source;
    }
    final dolbyProfile = source.hdrRoute?.source;
    final dolbySelected = dolbyProfile == MobileHdrSourceKind.dv5 ||
        mobileDolbyCompatibleBase(dolbyProfile) != null;
    if (!_vidzerRouting && !software && settings.pictureProcessing &&
        dolbySelected && source.hdrRoute?.toneMapToSdr != true) {
      _nativeOpening = _tryDolbyQuality(source);
      final ready = await _nativeOpening!;
      if (!mounted || _leaving) return;
      if (ready) {
        await _finishOpening(_source!);
        return;
      }
    }
    final outputPath = dolbySelected && !filterWithMpv
        ? MobileVideoOutputPath.directSurface
        : settings.pathFor(sdrSource: !source.plan.isHdr);
    final p10BaseSoftware = media3Software &&
        source.hdrRoute?.localProcessed == true &&
        mobileAv1Dolby10Base(source.hdrRoute?.source) != null;
    final videoCodec = source.plan.videoTrack?.codec?.trim().toLowerCase();
    final useMpvSoftware = source.softwareDecode &&
        MobileSoftwareVideo.mpvSoftwareFallbackCodecs.contains(videoCodec) &&
        (!media3Software || !availableSoftware.codecs.contains(videoCodec));
    final useVidzerRenderer = _vidzerRouting &&
        (useMpvSoftware || p10BaseSoftware || (!media3Software &&
            (source.hdrRoute?.localProcessed == true ||
                (filterWithMpv &&
                    outputPath != MobileVideoOutputPath.pictureProcessingToHdr) ||
                (!settings.pictureProcessing && source.hdrRoute?.toneMapToSdr == true))));
    final usesMedia3Audio = !mpvSoftware && !useVidzerRenderer &&
        outputPath != MobileVideoOutputPath.pictureProcessing &&
        outputPath != MobileVideoOutputPath.pictureProcessingToHdr &&
        source.hdrRoute?.toneMapToSdr != true &&
        !(!_media3P7Base && source.hdrRoute?.source == MobileHdrSourceKind.dv7 &&
            source.hdrRoute?.baseLayer == true);
    final actualCaps = usesMedia3Audio == audio.media3
        ? audio
        : usesMedia3Audio
            ? await MobileAudioCapabilities.probeMedia3()
            : await MobileAudioCapabilities.probe(_playback.primary);
    if (!mounted || _leaving) return;
    final selected = actualCaps.selectedTrack(source.plan);
    if (!_vidzerRouting && selected != null &&
        await actualCaps.supportsTrack(selected, source.plan.container) == false) {
      if (!mounted || _leaving) return;
      if (await chooseAnother(source.plan, actualCaps,
          allowNativeDolby: usesMedia3Audio)) {
        source = retriedWithAudio!;
        if (!mounted || _leaving) return;
        _source = source;
      } else if (!filterWithMpv && !software && settings.allowServerTranscode) {
        if (!mounted || _leaving) return;
        if (await _openServerAudioOnly(source.plan)) return;
        await _openServerSdr(source.plan);
        return;
      } else {
        throw const JellyfinApiException('当前播放内核不支持这条音轨。');
      }
    }
    if (source.delivery != VideoDelivery.directPlay) {
      throw const JellyfinApiException('没有可直放的原片。');
    }
    if (useVidzerRenderer) {
      _nativeOpening = _tryDolbyQuality(source,
          gpuNext: true, applyFilters: filterWithMpv,
          manualSoftware: mpvSoftware || p10BaseSoftware || useMpvSoftware,
          directDecode: !filterWithMpv);
      final ready = await _nativeOpening!;
      if (!mounted || _leaving) return;
      if (!ready) {
        if (_nativeVideoDecodeFailure && !_nativeNetworkFailure &&
            _tryAutomaticSoftware()) {
          return;
        }
        throw JellyfinApiException(_qualityStartupFailure ??
            '无法启动 Vidzer 画质处理。未自动切换。');
      }
      await _finishOpening(source);
      return;
    }
    if (media3Software) {
      _dolbyOpening = _tryDolby(source, strictSurface: true,
          softwareVideo: true,
          sdrToHdr: outputPath == MobileVideoOutputPath.sdrToHdr);
      final ready = await _dolbyOpening!;
      if (!mounted || _leaving) return;
      if (ready != DolbyStartup.ready) {
        final failure = _dolby?.terminalFailure ?? ready;
        final decoderFailed = _dolby?.videoDecoderFailed == true;
        await _useMpvAfterDolby();
        if (!mounted || _leaving) return;
        final video = source.plan.videoTrack;
        final hasMpvDecoder = _vidzerRouting &&
            outputPath == MobileVideoOutputPath.directSurface &&
            video != null && vidzerSoftware.acceptsManual(video);
        final tryVidzerSoftware = !source.plan.isHdr
            ? mobileSdrStartupFallback(failure,
                  videoDecoderFailed: decoderFailed,
                  media3SoftwareAvailable: false,
                  mpvSoftwareAvailable: hasMpvDecoder) ==
                MobileSdrFallback.mpvSoftware
            : failure == DolbyStartup.unsupported && hasMpvDecoder;
        if (tryVidzerSoftware) {
          final vidzerReady = await _tryOriginalVidzer(source, software: true);
          if (!mounted || _leaving) return;
          if (vidzerReady) {
            await _finishOpening(source);
            return;
          }
          throw JellyfinApiException(
              _qualityStartupFailure ?? '两个内核都未取得软解画面。');
        }
        throw JellyfinApiException(switch (failure) {
          DolbyStartup.network || DolbyStartup.sourceRejected =>
            '系统软解无法读取当前片源。',
          DolbyStartup.audioUnsupported => '系统软解无法播放这条音轨。',
          DolbyStartup.hdrProcessingUnavailable => '系统软解未能建立 HDR 输出。',
          _ => 'Media3 未取得软件解码首帧。未切换到硬解或 libmpv。',
        });
      }
      await _finishOpening(source);
      return;
    }
    if (source.hdrRoute?.toneMapToSdr == true) {
      final mapped = await _tryLocalSdr(source,
          manualSoftware: software, hardwareOnly: !software);
      if (!mounted || _leaving) return;
      if (mapped) {
        await _finishOpening(source);
        return;
      }
      if (_sdrNetworkFailure) {
        throw const JellyfinApiException('HDR 原片读取中断，未切换解码方式。');
      }
      if (!software && settings.allowServerTranscode && source.plan.isHdr) {
        await _openServerSdr(source.plan);
        return;
      }
      throw JellyfinApiException(software
          ? '当前片源软解转 SDR 失败。未自动切换。'
          : '本机未能将 HDR 原片转为 SDR。可以在播放页手动选择软解。');
    }
    final path = outputPath;
    if (!media3Software && path == MobileVideoOutputPath.pictureProcessingToHdr) {
      final engine = _playback.native;
      if (engine == null) {
        throw const JellyfinApiException('当前环境不支持 mpv 画质处理和 HDR 输出。');
      }
      _mpvPqRequested = true;
      _nativeOpening = _tryNative(source, engine,
          !_episodeTracks.empty || _explicitAudio != null, pq: true,
          manualSoftware: mpvSoftware);
      final ready = await _nativeOpening!;
      if (!mounted || _leaving) return;
      if (!ready) {
        await _nativeHdr?.detach();
        if (!mounted || _leaving) return;
        setState(() => _nativeVisible = false);
        if (_nativeVideoDecodeFailure && !_nativeNetworkFailure &&
            _tryAutomaticSoftware()) {
          return;
        }
        throw JellyfinApiException(_nativeNetworkFailure
            ? 'HDR 画质处理无法读取原片。'
            : mpvSoftware ? '未取得 FFmpeg 软解的 HDR 画面。未切回 SDR。'
                : '未取得 mediacodec-copy 解码的 HDR 画面。未切回 SDR。');
      }
    } else if (!software && path != MobileVideoOutputPath.pictureProcessing) {

      final converting = path == MobileVideoOutputPath.sdrToHdr;
      late final DolbyStartup ready;
      if (source.hdrRoute?.source == MobileHdrSourceKind.dv7 &&
          source.hdrRoute?.baseLayer == true) {
        // Media3 1.11.1 does not declare P7 as an alternative HEVC MIME.
        ready = await _startDolbyCompatibility(source);
      } else {
        _dolbyOpening = _tryDolby(
          source,
          strictSurface: true,
          sdrToHdr: converting,
          pictureProcessing: settings.pictureProcessing,
        );
        ready = await _dolbyOpening!;
      }
      if (!mounted || _leaving) return;
      if (ready != DolbyStartup.ready) {
        var terminal = _dolby?.terminalFailure ?? ready;
        var decoderFailed = _dolby?.videoDecoderFailed == true;
        if (_dolby != null || _dolbyVisible) await _useMpvAfterDolby();
        if (!mounted || _leaving) return;
        if (terminal == DolbyStartup.audioUnsupported && _explicitAudio == null) {
          if (await chooseAnother(source.plan, actualCaps)) {
            if (!mounted || _leaving) return;
            source = retriedWithAudio!;
            _source = source;
            _dolbyOpening = _tryDolby(source, strictSurface: true,
                sdrToHdr: converting, pictureProcessing: settings.pictureProcessing);
            final alternate = await _dolbyOpening!;
            if (!mounted || _leaving) return;
            if (alternate == DolbyStartup.ready) {
              await _finishOpening(source);
              return;
            }
            terminal = _dolby?.terminalFailure ?? alternate;
            decoderFailed = _dolby?.videoDecoderFailed == true;
            await _useMpvAfterDolby();
            if (terminal == DolbyStartup.network || terminal == DolbyStartup.sourceRejected) {
              throw const JellyfinApiException('换音轨后无法读取当前片源。');
            }
          }
        }
        if (!mounted || _leaving) return;
        if (_vidzerRouting && !converting && terminal == DolbyStartup.unsupported &&
            source.hdrRoute?.source == MobileHdrSourceKind.dv5) {
          final mpvAudio = await MobileAudioCapabilities.probe(_playback.primary);
          final p5 = await original(caps: mpvAudio, edition: source.plan.mediaSourceId,
              forceLocalP5: true);
          if (!mounted || _leaving) return;
          _nativeOpening = _tryDolbyQuality(p5, gpuNext: true, applyFilters: false);
          if (await _nativeOpening!) {
            if (mounted && !_leaving) await _finishOpening(p5);
            return;
          }
          if (!mounted || _leaving) return;
          if (_nativeVideoDecodeFailure && !_nativeNetworkFailure &&
              _tryAutomaticSoftware()) {
            return;
          }
          throw JellyfinApiException(_qualityStartupFailure ??
              'Vidzer 未能还原 P5 色彩。');
        }
        if (!converting && terminal == DolbyStartup.unsupported &&
            mobileDolbyCompatibleBase(source.hdrRoute?.source) != null &&
            source.hdrRoute?.output.dolbyProfile != null) {
          final fallbackAudio = !_media3P7Base && source.hdrRoute?.source == MobileHdrSourceKind.dv7
              ? await MobileAudioCapabilities.probe(_playback.primary)
              : audio;
          if (!mounted || _leaving) return;
          var compatible = await _negotiateDolbyBase(source, fallbackAudio,
              allowDolbyHdr10Plus: !settings.pictureProcessing);
          if (!mounted || _leaving) return;
          if (compatible != null) {
            _source = compatible;
            var result = await _startDolbyCompatibility(compatible);
            if (!mounted || _leaving) return;
            if (result == DolbyStartup.unsupported &&
                compatible.hdrRoute?.output == MobileHdrFormat.hdr10Plus) {
              compatible = await _negotiateDolbyBase(source, fallbackAudio);
              if (!mounted || _leaving) return;
              if (compatible != null) {
                _source = compatible;
                result = await _startDolbyCompatibility(compatible);
              }
            }
            if (!mounted || _leaving) return;
            if (result == DolbyStartup.ready && compatible != null) {
              await _finishOpening(compatible);
              return;
            }
            if (result == DolbyStartup.network ||
                result == DolbyStartup.sourceRejected) {
              throw const JellyfinApiException('杜比兼容底层读取失败，未请求服务器转码。');
            }
            _source = source;
          }
        }
        final ordinarySdr = !converting && !source.plan.isHdr;
        final video = source.plan.videoTrack;
        final hasMpvDecoder = _vidzerRouting &&
            video != null && vidzerSoftware.acceptsManual(video);
        MobileSdrFallback? fallback;
        if (ordinarySdr && video != null) {
          final media3Software = terminal == DolbyStartup.unsupported && decoderFailed
              ? await MobileSoftwareVideo.probeMedia3()
              : const MobileSoftwareVideo.disabled();
          if (!mounted || _leaving) return;
          fallback = mobileSdrStartupFallback(terminal,
              videoDecoderFailed: decoderFailed,
              media3SoftwareAvailable: media3Software.acceptsManual(video),
              mpvSoftwareAvailable: hasMpvDecoder);
          if (fallback == MobileSdrFallback.media3Software) {
            _dolbyOpening = _tryDolby(source, strictSurface: true, softwareVideo: true);
            final softwareReady = await _dolbyOpening!;
            if (!mounted || _leaving) return;
            if (softwareReady == DolbyStartup.ready) {
              await _finishOpening(source);
              return;
            }
            terminal = _dolby?.terminalFailure ?? softwareReady;
            await _useMpvAfterDolby();
            if (!mounted || _leaving) return;
            // An inconclusive soft startup can still follow a confirmed hard decode failure.
            fallback = mobileSdrStartupFallback(terminal,
                videoDecoderFailed: true,
                media3SoftwareAvailable: false,
                mpvSoftwareAvailable: hasMpvDecoder);
          }
        }
        final triedMpvSoftware = fallback == MobileSdrFallback.mpvSoftware;
        if (triedMpvSoftware) {
          final ready = await _tryOriginalVidzer(source, software: true);
          if (!mounted || _leaving) return;
          if (ready) {
            await _finishOpening(source);
            return;
          }
          if (_nativeNetworkFailure) {
            throw const JellyfinApiException('libmpv 无法读取原片。');
          }
        }
        if (!ordinarySdr && terminal == DolbyStartup.unsupported &&
            (decoderFailed || (!converting && hasVidzerAv1Decoder &&
                mobileAv1HighSdr(video))) &&
            _tryAutomaticSoftware()) {
          return;
        }
        if (!ordinarySdr && _vidzerRouting && !converting &&
            terminal == DolbyStartup.unsupported &&
            source.hdrRoute?.output.dolbyProfile == null &&
            await _tryOriginalVidzer(source)) {
          if (mounted && !_leaving) await _finishOpening(source);
          return;
        }
        if (!mounted || _leaving) return;
        if (!converting &&
            settings.allowServerTranscode &&
            (terminal == DolbyStartup.unsupported || terminal == DolbyStartup.mediaFormat ||
                terminal == DolbyStartup.audioUnsupported)) {
          if (terminal == DolbyStartup.audioUnsupported &&
              await _openServerAudioOnly(source.plan)) {
            return;
          }
          await _openServerSdr(source.plan);
          return;
        }
        throw JellyfinApiException(switch (terminal) {
          DolbyStartup.network || DolbyStartup.sourceRejected => '原生直出无法读取原片。',
          DolbyStartup.audioUnsupported => '系统无法播放此音轨。',
          DolbyStartup.hdrProcessingUnavailable => '未能建立 SDR 转 HDR 输出。未切回 SDR。',
          _ => converting
              ? 'SDR 转 HDR 未取得有效 HDR 首帧。未切回 SDR。'
              : triedMpvSoftware
                  ? _qualityStartupFailure ?? 'Media3 和 libmpv 都未取得视频首帧。'
                  : '原生直出未取得首帧。未切换到其他解码路径。',
        });
      }
    } else {
      final native = _playback.native;
      if (native == null) {
        throw const JellyfinApiException('当前环境不支持画质处理。');
      }
      await _prepareTexture();
      if (!mounted || _leaving) return;
      final frame = _video!.waitUntilFirstFrameRendered;
      final options = <String, String>{
        'hwdec': software ? 'no' : 'mediacodec-copy',
        'hwdec-software-fallback': 'no',
        if (settings.pictureProcessing)
          for (final option in MobilePicturePreset.balanced.options.entries)
            option.key.option: option.value,
      };
      for (final option in options.entries) {
        await native.setProperty('options/${option.key}', option.value);
      }
      _openingFile = _openCurrentFile(source, startPaused: !_episodeTracks.empty || _explicitAudio != null);
      await _openingFile;
      if (!mounted || _leaving) return;
      if (!_episodeTracks.empty || _explicitAudio != null) {
        await _restoreEpisodeTracks();
        if (!mounted || _leaving) return;
        if (!_background) await _player.play();
      }
      try {
        await frame.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        await _player.stop();
        if (_nativeVideoDecodeFailure && !_nativeNetworkFailure &&
            _tryAutomaticSoftware()) {
          return;
        }
        throw JellyfinApiException(software
            ? '软件解码未取得首帧。未切换解码方式。'
            : '画质处理未取得首帧。未切换解码方式。');
      }
      if (!mounted || _leaving) return;
      final actual = await native.getProperty('hwdec-current');
      if (software
          ? !const {'', 'no'}.contains(actual.trim())
          : actual.trim() != 'mediacodec-copy') {
        await _player.stop();
        throw JellyfinApiException(software
            ? '未能建立指定的软件解码路径。'
            : '画质处理未取得硬解回读画面。未切换解码器。');
      }
      if (!mounted || _leaving) return;
      setState(() {
        _firstTextureFrame = true;
        _hasShownInitialPicture = true;
      });
    }
    await _finishOpening(source);
  }

  Future<bool> _tryOriginalVidzer(MobileVideoSource source,
      {bool software = false}) async {
    if (source.delivery != VideoDelivery.directPlay || !mounted || _leaving) {
      return false;
    }
    _nativeOpening = _tryDolbyQuality(source, gpuNext: true, applyFilters: false,
        manualSoftware: software, directDecode: !software);
    return await _nativeOpening!;
  }

  Future<bool> _tryDolbyQuality(MobileVideoSource original,
      {bool gpuNext = false, bool applyFilters = true,
       bool manualSoftware = false, bool directDecode = false}) async {
    _qualityStartupFailure = null;
    bool cannotStart(String reason) {
      _qualityStartupFailure = '$reason。未自动切换。';
      return false;
    }
    final base = mobileDolbyCompatibleBase(original.hdrRoute?.source) ??
        original.hdrRoute?.output ?? MobileHdrFormat.sdrBase;
    final engine = _playback.native;
    if (engine == null) return cannotStart('未取得 Vidzer 播放器');
    if (original.delivery != VideoDelivery.directPlay) {
      return cannotStart('画质处理要求直放原片');
    }
    if (!gpuNext && base != MobileHdrFormat.hdr10 && base != MobileHdrFormat.hlg) {
      return cannotStart('片源没有可用的 HDR 基础层');
    }
    final caps = await MobileAudioCapabilities.probe(_playback.primary);
    if (!mounted || _leaving) return false;
    final selected = caps.selectedTrack(original.plan);
    if (!_vidzerRouting && selected != null &&
        await caps.supportsTrack(selected, original.plan.container) == false) {
      return cannotStart('Vidzer 不支持当前音轨，不能启动画质处理');
    }
    if (!mounted || _leaving) return false;
    final MobileVideoSource? compatible;
    try {
      compatible = gpuNext || original.hdrRoute?.baseLayer == true
          ? original
          : await _negotiateDolbyBase(original, caps);
    } on JellyfinApiException {
      return cannotStart('未取得可处理的杜比基础层片源');
    }
    final source = compatible;
    if (!mounted || _leaving) return false;
    if (source == null || (!gpuNext && source.hdrRoute?.output != base)) {
      return cannotStart('未取得可处理的片源');
    }
    final displays = gpuNext
        ? await const AndroidHdrFormatCapabilities().displayTypes()
        : const <int>{2};
    final videoTrack = source.plan.videoTrack;
    final proResHdr10 = videoTrack?.codec?.trim().toLowerCase() == 'prores' &&
        source.hdrRoute?.output == MobileHdrFormat.hdr10;
    if (proResHdr10 && !displays.contains(MobileHdrFormat.hdr10.displayType)) {
      return cannotStart('当前显示器未报告 HDR10 支持');
    }
    final displayModes = proResHdr10
        ? const ['pq']
        : mobileProcessedDisplayModes(
            source.hdrRoute?.source, source.plan.isHdr, displays);
    var preferDav1d = false;
    if (manualSoftware && videoTrack != null &&
        MobileSoftwareVideo.codec(videoTrack) == 'av1') {
      try {
        preferDav1d = MobileSoftwareVideo.hasDav1d(
          await engine.getProperty('decoder-list', waitForInitialization: false)
              .timeout(const Duration(milliseconds: 450)),
        );
      } catch (_) {
        // Keep mpv's default selection when the exact decoder is unreported.
      }
    }
    final av1BaseOnly = mobileAv1Dolby10Base(source.hdrRoute?.source) != null;
    final dolbyProfile = videoTrack?.isDolbyVision == true && !av1BaseOnly
        ? videoTrack?.dolbyVisionProfile : null;
    final handle = await _playback.primary.handle;
    if (!mounted || _leaving) return false;
    if (!MobileDolbyQuality.hasNativeHandle(handle)) {
      return cannotStart('Vidzer 播放器未返回原生句柄');
    }

    _nativeFailed = false;
    _nativeNetworkFailure = false;
    _nativeSurface = Completer<MethodChannel?>();
    setState(() {
      _nativeViewGeneration++;
      _nativeVisible = true;
      _dolbyQualityAttempt = true;
    });
    final channel = await _nativeSurface!.future.timeout(
        const Duration(seconds: 2), onTimeout: () => null);
    if (!mounted || _leaving) return false;
    if (channel == null) {
      setState(() {
        _nativeVisible = false;
        _dolbyQualityAttempt = false;
      });
      return cannotStart('Android 未创建画质处理显示窗口');
    }
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: handle,
      read: (name) async {
        try {
          return await engine.getProperty(name, waitForInitialization: false)
              .timeout(const Duration(milliseconds: 450));
        } catch (_) {
          return '';
        }
      },
      write: (name, value) => engine.setProperty(name, value,
          waitForInitialization: false).timeout(const Duration(milliseconds: 450)),
      stop: _player.stop,
      current: () => _nativeCurrent,
      onLost: _nativeLost,
    );
    _dolbyQuality = quality;
    _source = source;
    final lanTrace = source.url.scheme == 'http' &&
        source.delivery == VideoDelivery.directPlay ? MobileLanReadTrace() : null;
    final ready = await quality.start(base, {
      if (applyFilters)
        for (final option in MobilePicturePreset.balanced.options.entries)
          option.key.option: option.value,
    }, () async {
      final restore = !_episodeTracks.empty || _explicitAudio != null;
      _openingFile = _openCurrentFile(source, startPaused: restore, lanTrace: lanTrace);
      await _openingFile!.timeout(const Duration(seconds: 9));
      if (restore && _nativeCurrent) {
        await _restoreEpisodeTracks();
        if (!_background && _nativeCurrent) await _player.play();
      }
    }, gpuNext: gpuNext, dolbyProfile: dolbyProfile, displayModes: displayModes,
        allow8BitDolby: source.hdrRoute?.source == MobileHdrSourceKind.dv82,
        trustDolbyFrameMetadata: const {
          MobileHdrSourceKind.dv5, MobileHdrSourceKind.dv81,
        }.contains(source.hdrRoute?.source),
        manualSoftware: manualSoftware,
        preferDav1d: preferDav1d,
        av1BaseOnly: av1BaseOnly,
        verifyInputTransfer: proResHdr10,
        directDecode: mobileVidzerUsesDirectDecode(
          source.hdrRoute?.source, requested: directDecode,
        ));
    if (ready && _nativeCurrent) {
      setState(() {
        _nativeActive = true;
        _dolbyQualityReady = true;
        _hasShownInitialPicture = true;
      });
      return true;
    }
    _qualityStartupFailure = _nativeNetworkFailure
        ? '画质处理无法读取当前片源。未自动切换。'
        : '${quality.failure}。未自动切换。';
    if (lanTrace != null) {
      _qualityStartupFailure = '$_qualityStartupFailure\n${lanTrace.summary}';
    }
    final detached = await quality.close();
    if (!mounted || _leaving) return false;
    _source = original;
    _dolbyQuality = null;
    setState(() {
      _nativeVisible = false;
      _dolbyQualityAttempt = false;
      _nativeFailed = false;
    });
    if (!detached) {
      throw const JellyfinApiException('无法关闭画质渲染窗口，请返回后重试。');
    }
    return false;
  }

  Future<MobileVideoSource?> _negotiateDolbyBase(
      MobileVideoSource original, MobileAudioCapabilities audio,
      {bool allowDolbyHdr10Plus = false}) async {
    final id = original.plan.mediaSourceId;
    if (id.isEmpty) return null;
    try {
      final candidate = await negotiateMobileSource(
        widget.api,
        widget.item,
        mode: MobileSourceMode.originalOnly,
        useFixedOriginalProfile: true,
        audio: audio,
        allowNativeDolby: false,
        allowDolbyHdr10Plus: allowDolbyHdr10Plus,
        allowLocalHdrToneMap: _allowSdrToneMap,
        mediaSourceId: id,
        audioStreamIndex: _explicitAudio?.index ?? original.plan.activeServerAudioIndex,
        resumeAt: original.resume,
      );
      if (candidate.delivery != VideoDelivery.directPlay ||
          !isSameEditionDolbyBase(
            originalId: id,
            originalRoute: original.hdrRoute,
            fallbackId: candidate.plan.mediaSourceId,
            fallbackRoute: candidate.hdrRoute,
          )) {
        return null;
      }
      return candidate;
    } on JellyfinNoPlaybackPath {
      return null;
    } on MobileOriginalUnsupported {
      return null;
    }
  }

  Future<DolbyStartup> _startDolbyCompatibility(MobileVideoSource source) async {
    final route = source.hdrRoute;
    if (route == null || !route.baseLayer) return DolbyStartup.unsupported;
    if (route.output == MobileHdrFormat.hdr10Plus) {
      _dolbyOpening = _tryDolby(source, strictSurface: true);
      final result = await _dolbyOpening!;
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      if (result != DolbyStartup.ready) await _useMpvAfterDolby();
      return result;
    }
    if (route.toneMapToSdr || (!_media3P7Base && route.source == MobileHdrSourceKind.dv7)) {
      final caps = await MobileAudioCapabilities.probe(_playback.primary);
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      final track = caps.selectedTrack(source.plan);
      if (!_vidzerRouting && track != null &&
          await caps.supportsTrack(track, source.plan.container) == false) {
        return DolbyStartup.audioUnsupported;
      }
    }
    if (route.toneMapToSdr) {
      if (_vidzerRouting) {
        _nativeOpening = _tryDolbyQuality(source, gpuNext: true,
            applyFilters: false, directDecode: true);
        if (await _nativeOpening!) return DolbyStartup.ready;
        return _nativeNetworkFailure ? DolbyStartup.network : DolbyStartup.unsupported;
      }
      final mapped = await _tryLocalSdr(source, hardwareOnly: true);
      if (mapped) return DolbyStartup.ready;
      return _sdrNetworkFailure ? DolbyStartup.network : DolbyStartup.unsupported;
    }
    if (!_media3P7Base && route.source == MobileHdrSourceKind.dv7) {
      final native = _playback.native;
      if (native == null ||
          !canTryNativeHdr(delivery: source.delivery, tracks: source.plan.tracks,
              route: route)) {
        return DolbyStartup.unsupported;
      }
      try {
        await native.setProperty('options/hwdec-software-fallback', 'no',
            waitForInitialization: false);
      } catch (_) {
        return DolbyStartup.unsupported;
      }
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      _nativeOpening = _tryNative(source, native, !_episodeTracks.empty);
      final opened = await _nativeOpening!;
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      if (opened) return DolbyStartup.ready;
      if (!await (_nativeHdr?.detach() ?? Future.value(true))) {
        throw const JellyfinApiException('无法安全关闭兼容底层的显示窗口。');
      }
      if (!mounted || _leaving) return DolbyStartup.unsupported;
      setState(() => _nativeVisible = false);
      return _nativeNetworkFailure ? DolbyStartup.network : DolbyStartup.unsupported;
    }
    _dolbyOpening = _tryDolby(source, strictSurface: true);
    final result = await _dolbyOpening!;
    if (!mounted || _leaving) return DolbyStartup.unsupported;
    if (result != DolbyStartup.ready) await _useMpvAfterDolby();
    return result;
  }

  Future<MediaTrackInfo?> _chooseCompatibleAudio(
      PlaybackPlan original, MobileAudioCapabilities caps) async {
    final selected = caps.selectedTrack(original);
    final available = <MediaTrackInfo>[];
    for (final track in original.tracks) {
      if (track.type != 'Audio' || track.isExternal == true ||
          track.index == null || track.index == selected?.index) {
        continue;
      }
      if (await caps.supportsTrack(track, original.container) == true) {
        available.add(track);
      }
    }
    if (available.isEmpty || !mounted || _leaving) return null;
    return showDialog<MediaTrackInfo>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('当前音轨不兼容，选择另一条'),
        children: [
          for (final track in available)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, track),
              child: Text([
                if (track.language?.isNotEmpty == true) track.language!,
                if (track.codec?.isNotEmpty == true) track.codec!.toUpperCase(),
                if (track.channelCount != null) '${track.channelCount} 声道',
                '音轨 ${track.index}',
              ].join(' · ')),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('不换音轨'),
          ),
        ],
      ),
    );
  }

  AudioTrack? _explicitAudioMatch(Tracks tracks, MediaTrackInfo wanted) {
    final codec = canonicalMobileAudioCodec(wanted.codec);
    if (codec == null) return null;
    final candidates = tracks.audio.where((track) =>
        isRealTrack(track.id) &&
        canonicalMobileAudioCodec(track.codec) == codec &&
        (wanted.channelCount == null || track.channelscount == null ||
            track.channelscount == wanted.channelCount) &&
        (wanted.sampleRate == null || track.samplerate == null ||
            track.samplerate == wanted.sampleRate)).toList();
    if (candidates.length == 1) return candidates.single;
    final language = wanted.language?.trim().toLowerCase();
    final sameLanguage = candidates
        .where((track) => language != null && track.language?.trim().toLowerCase() == language)
        .toList();
    if (sameLanguage.length == 1) return sameLanguage.single;
    final title = wanted.title?.trim().toLowerCase();
    final sameTitle = (sameLanguage.isEmpty ? candidates : sameLanguage)
        .where((track) => title != null && track.title?.trim().toLowerCase() == title)
        .toList();
    return sameTitle.length == 1 ? sameTitle.single : null;
  }

  Future<MobileHdrRoute?> _serverAudioHdrRoute(PlaybackPlan original) async {
    final track = original.videoTrack;
    final kind = track == null ? null : hdrSourceKind(track);
    if (track == null || kind == null) return null;
    final caps = const AndroidHdrFormatCapabilities();
    final displays = await caps.displayTypes();
    for (final output in hdrOutputOrder(kind, codec: mobileHdrCodec(track))) {
      if (kind == MobileHdrSourceKind.dv7 && output.dolbyProfile == null) continue;
      if ((output.displayType == 0 || displays.contains(output.displayType)) &&
          await caps.supports(output, track)) {
        return MobileHdrRoute(kind, output);
      }
    }
    return null;
  }

  Future<bool> _openServerAudioOnly(PlaybackPlan original) async {
    final hdr = original.isHdr ? await _serverAudioHdrRoute(original) : null;
    if (!mounted || _leaving || (original.isHdr && hdr == null)) return false;
    final compatible = await negotiateServerAudioFallback(
      widget.api, widget.item,
      original: original,
      route: hdr,
      resumeAt: widget.decoderResume ?? _source?.resume ?? widget.item.resumeAt,
    );
    if (compatible == null || !mounted || _leaving) return false;
    _explicitAudio = null; // The selected stream is now AAC in the server playlist.
    _source = compatible;
    _dolbyOpening = _tryDolby(compatible, strictSurface: true, serverAudioOnly: true);
    final ready = await _dolbyOpening!;
    if (!mounted || _leaving) return false;
    if (ready == DolbyStartup.ready) {
      await _finishOpening(compatible);
      return true;
    }
    await _useMpvAfterDolby();
    if (ready == DolbyStartup.network || ready == DolbyStartup.sourceRejected) {
      throw const JellyfinApiException('无法读取服务器的音频兼容流，未切换视频编码。');
    }
    return false;
  }

  Future<void> _openServerSdr(PlaybackPlan original) async {
    final compatible = await negotiateServerSdr(
      widget.api, widget.item,
      original: original,
      resumeAt: widget.decoderResume ?? _source?.resume ?? widget.item.resumeAt,
    );
    if (!mounted || _leaving) return;
    _source = compatible;
    _dolbyOpening = _tryDolby(compatible,
        strictSurface: true, expectServerSdr: true);
    final ready = await _dolbyOpening!;
    if (!mounted || _leaving) return;
    if (ready != DolbyStartup.ready) {
      await _useMpvAfterDolby();
      throw const JellyfinApiException('Jellyfin 转码流未建立可验证的 H.264 SDR 播放。');
    }
    await _finishOpening(compatible);
  }

  Future<void> _openAudioOnly(MobileVideoSource source) async {
    final restore = !_episodeTracks.empty || _explicitAudio != null;
    _openingFile = _openCurrentFile(source, startPaused: restore);
    await _openingFile;
    if (!mounted || _leaving) return;
    bool hasAudio(Tracks tracks) => tracks.audio.any((t) => isRealTrack(t.id));
    if (!hasAudio(_player.state.tracks)) {
      try {
        await _player.stream.tracks.firstWhere(hasAudio)
            .timeout(const Duration(seconds: 9));
      } on TimeoutException {
        await _player.stop();
        throw const JellyfinApiException('已打开原片，但播放器没有读到可用的音轨。');
      }
    }
    if (!mounted || _leaving) return;
    if (restore) {
      await _restoreEpisodeTracks();
      if (mounted && !_leaving && !_background) await _player.play();
    }
    await _finishOpening(source);
  }

  Future<void> _finishOpening(MobileVideoSource source) async {
    final plan = source.plan;
    if (!mounted || _leaving) return;
    setState(() {
      _opened = true;
      if (!_awaitingFirstFrame && _error == _noFirstFrame) _error = null;
    });
    if (!_startingPlayback) _initialPlaybackDeadline?.cancel();
    _observePlaybackOutput();
    unawaited(_refreshActualDecoder());
    if (_watchHdmi && _playback.native != null) {
      unawaited(_refreshMpvAudio());
      _mpvAudioWatch = Timer.periodic(
          const Duration(seconds: 2), (_) => unawaited(_refreshMpvAudio()));
    }
    if (_originalTimeline &&
        source.sourceCount == 1 &&
        VideoSegment.sameItem(widget.item.id, plan.mediaSourceId)) {
      unawaited(_loadSegments(plan));
    }
    if (_background) await _player.pause();
    if (!mounted || _leaving) return;
    if (widget.hdr10Trial) return;
    if (_player.state.playing && !_background) {
      _report.begin(plan,
          position: _position, paused: false, playMethod: _reportMethod);
    }
    _heartbeat = PlaybackReporter.heartbeat(() async {
      if (!_retrying) {
        _report.progress(position: _position, paused: _pausedForReport);
      }
    });
  }

  Future<void> _open() async {
    _initialPlaybackDeadline?.cancel();
    _initialPlaybackDeadline = Timer(const Duration(seconds: 28), () {
      if (!mounted ||
          _leaving ||
          _background ||
          !_startingPlayback ||
          _error != null ||
          _retrying ||
          _startupRecovery.pending) {
        return;
      }
      setState(() {
        _error = _source == null
            ? '等待服务器返回可播片源超时。请返回后重试。'
            : _audioOnly ? '等待原片音轨超时。请返回后重试。' : _noFirstFrame;
      });
    });
    try {
      final output = widget.videoOutput;
      if (output != null && !widget.hdr10Trial) {
        await _openConfiguredOutput(output);
        return;
      }
      final (audio, software, media3TrueHd) = await (
        MobileAudioCapabilities.probe(_playback.primary),
        widget.hdr10Trial
            ? Future.value(const MobileSoftwareVideo.disabled())
            : MobileSoftwareVideo.probe(_playback.primary),
        widget.hdr10Trial ? Future.value(false) : MobileAudioCapabilities.media3HasTrueHd(),
      ).wait;
      _softwareCaps = software;
      if (!mounted || _leaving) return;
      var source = widget.hdr10Trial
          ? await negotiateMobileHdr10Trial(widget.api, widget.item,
              audio: audio)
          : await negotiateMobileSource(
              widget.api,
              widget.item,
              mode: widget.sourceMode,
              useFixedOriginalProfile: true,
              audio: audio,
              software: software,
              allowLocalHdrToneMap: _allowSdrToneMap,
              allowMedia3TrueHd: media3TrueHd,
            );
      if (!mounted || _leaving) return;
      _source = source;
      if (!widget.hdr10Trial && source.audioOnly) {
        await _openAudioOnly(source);
        return;
      }
      var dolbyPlaying = false;
      if (source.hdrRoute?.usesMedia3 == true) {
        if (!await _visibility.whenVisible() || !mounted || _leaving) return;
        final revision = _visibility.revision;
        _dolbyOpening = _tryDolby(source);
        var result = await _dolbyOpening!;
        if (!mounted || _leaving) return;
        if (result == DolbyStartup.unsupported &&
            revision != _visibility.revision) {
          // A hidden SurfaceView isn't a hardware-capability failure.
          // Recreate this native surface once on the same original.
          await _useMpvAfterDolby();
          if (!await _visibility.whenVisible() || !mounted || _leaving) return;
          _dolbyOpening = _tryDolby(source,
              startPaused: source.hdrRoute?.media3Hdr10Base != true);
          result = await _dolbyOpening!;
          if (!mounted || _leaving) return;
        }
        dolbyPlaying = result == DolbyStartup.ready;
        if (!dolbyPlaying) {
          await _useMpvAfterDolby();
          if (!mounted || _leaving) return;
          if (result == DolbyStartup.network ||
              result == DolbyStartup.sourceRejected) {
            throw const JellyfinApiException('无法读取杜比视界原片，请检查服务器连接或登录。');
          }
          if (!await _visibility.whenVisible() || !mounted || _leaving) return;
          // Re-negotiate at most once without advertising a Dolby decoder.
          // Strict originals can choose a compatible base or another original,
          // never a server conversion; P5 has no base layer.
          source = await negotiateMobileSource(
            widget.api,
            widget.item,
            mode: widget.sourceMode,
            useFixedOriginalProfile: true,
            audio: audio,
            software: software,
            allowNativeDolby: false,
            allowLocalHdrToneMap: _allowSdrToneMap,
          );
          if (!mounted || _leaving) return;
          _source = source;
        }
      }
      if (!dolbyPlaying && source.hdrRoute?.toneMapToSdr == true) {
        final mapped = await _tryLocalSdr(source);
        if (!mounted || _leaving) return;
        if (!mapped) {
          if (_sdrNetworkFailure) {
            throw const JellyfinApiException('无法读取 HDR 原片，请检查服务器连接。');
          }
          if (widget.sourceMode.directPlayOnly) {
            throw const JellyfinApiException(
                '本机没能确认 HDR 转 SDR，强制原画未请求转码。可换 SDR 版本，或改用原画优先。');
          }
          source = await negotiateMobileSource(
            widget.api,
            widget.item,
            mode: widget.sourceMode,
            audio: audio,
            software: software,
            sdrCompatibilityOnly: true,
          );
          if (!mounted || _leaving) return;
          _source = source;
        }
      }
      final plan = source.plan;
      final native = _playback.native;
      if (widget.highBitrateCache && native != null) {
        _videoCache = await MobileVideoCache.prepare(
          enabled: true,
          isNetworkVideo: const {'https', 'http'}.contains(source.url.scheme),
          isCurrent: () => mounted && !_leaving && identical(source, _source),
          // Audio capability probing has already initialized this instance.
          read: (key) => native.getProperty(key, waitForInitialization: false),
          write: (key, value) =>
              native.setProperty(key, value, waitForInitialization: false),
        );
      }
      if (!mounted || _leaving) return;
      if (native != null &&
          MobileNetworkRecovery.supports(
            source.url,
            original: source.canUseOriginalTimelineFeatures,
            trial: widget.hdr10Trial,
          )) {
        _rangeReconnect = await MobileNetworkRecovery.configure(
          read: (key) => native.getProperty(key, waitForInitialization: false),
          write: (key, value) => native.setProperty(
            key,
            value,
            waitForInitialization: false,
          ),
          current: () => mounted && !_leaving && identical(source, _source),
        );
      }
      if (!mounted || _leaving) return;
      final restoreEpisodeTracks = !widget.hdr10Trial && !_episodeTracks.empty;
      var nativeReady = dolbyPlaying || _sdrVerified;
      if (!nativeReady &&
          !widget.hdr10Trial &&
          !_background &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          native != null &&
          canTryNativeHdr(
              delivery: source.delivery,
              tracks: plan.tracks,
              route: source.hdrRoute)) {
        _nativeOpening = _tryNative(source, native, restoreEpisodeTracks);
        nativeReady = await _nativeOpening!;
        if (!mounted || _leaving) return;
        if (!nativeReady) {
          if (!await (_nativeHdr?.detach() ?? Future.value(true))) {
            throw const JellyfinApiException('无法安全切换原生显示，请返回后重开。');
          }
          if (_nativeNetworkFailure) {
            throw const JellyfinApiException('无法读取视频，请检查服务器连接或登录状态。');
          }
        }
      }
      if (!nativeReady) {
        await _prepareTexture();
        if (!mounted || _leaving || _error != null) return;
        final video = _video;
        if (video != null) {
          unawaited(video.waitUntilFirstFrameRendered.then<void>((_) {
            if (!mounted || _leaving || !identical(_video, video)) return;
            setState(() {
              _firstTextureFrame = true;
              _hasShownInitialPicture = true;
              if (_opened && _error == _noFirstFrame) _error = null;
            });
            if (!_startingPlayback) _initialPlaybackDeadline?.cancel();
          }).catchError((Object _) {}));
        }
        if (_eligibleForStartupRecovery) _startupClock.start();
        _openingFile =
            _openCurrentFile(source, startPaused: restoreEpisodeTracks);
        await _openingFile;
        if (restoreEpisodeTracks && mounted && !_leaving) {
          await _restoreEpisodeTracks();
          if (mounted && !_leaving && !_background) await _player.play();
        }
      }
      await _finishOpening(source);
    } on JellyfinApiException catch (e) {
      if (mounted && !_leaving) setState(() => _error = e.message);
    } on TimeoutException {
      if (mounted && !_leaving) setState(() => _error = _noFirstFrame);
    } catch (_) {
      if (mounted && !_leaving) {
        setState(() => _error = '无法打开当前片源，请确认服务器连接和播放策略。');
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_pip case final pip?) {
      pip.lifecycle(state);
    } else if (state == AppLifecycleState.resumed) {
      _returnToForeground();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _pauseInBackground();
    }
  }

  void _pauseInBackground() {
    if (!mounted || _leaving || _background) return;
    _background = true;
    _visibility.hide();
    unawaited(_dolby?.setForeground(false).catchError((Object _) {}));
    unawaited(_gestureLevels?.restore());
    _cancelAutoplay();
    if (_waitingForConnection) _clearConnectionWait();
    _retryDelay?.cancel();
    if (_startupRecovery.pending) setState(_startupRecovery.cancelPending);
    unawaited(_player.pause().catchError((Object _) {}));
  }

  Future<void> _finish() {
    final previous = _exitReport;
    if (previous != null) return previous;
    _visibility.close();
    unawaited(_gestureLevels?.restore());
    _heartbeat?.cancel();
    _mpvAudioWatch?.cancel();
    _mpvDirectAudio?.close();
    _cancelAutoplay(rebuild: false);
    _networkWaitDeadline?.cancel();
    _pictureExtentDebounce?.cancel();
    _retryDelay?.cancel();
    _retryDeadline?.cancel();
    final plan = _plan;
    final finalPosition = _position;
    return _exitReport = !widget.hdr10Trial && _opened && plan != null
        ? _report.end(plan, position: finalPosition, saveOnExit: true)
        : Future<void>.value();
  }

  Future<void> _leave() {
    final report = _finish();
    unawaited(_player.pause().catchError((Object _) {}));
    return report;
  }

  Future<void> _disposePlayback() async {
    if (_dolbyOpening != null) {
      _dolby?.abortStartup();
      await _dolbyOpening?.catchError((Object _) => DolbyStartup.unsupported);
    }
    if (_nativeOpening != null) {
      await _nativeOpening?.catchError((Object _) => false);
      await _nativeFallback?.catchError((Object _) {});
      await _nativeHdr?.detach();
    }
    await _dolbyQuality?.close();
    try {
      await _player.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposeStarted = true;
    _outputBadge.dispose();
    _initialPlaybackDeadline?.cancel();
    final pending = _nativeSurface;
    if (pending != null && !pending.isCompleted) pending.complete(null);
    final dolbyPending = _dolbySurface;
    if (dolbyPending != null && !dolbyPending.isCompleted) {
      dolbyPending.complete(null);
    }
    if (widget.presentation == null) unawaited(_presentation.release());
    WidgetsBinding.instance.removeObserver(this);
    _pip?.dispose();
    unawaited(_cancelPlayerObservers());
    unawaited(_finish());
    _secondary?.dispose();
    unawaited(_disposePlayback());
    super.dispose();
  }

  bool get _canUseTools =>
      mounted && _opened && !_leaving && !_retrying && _error == null;

  Future<void> _loadSegments(PlaybackPlan plan) async {
    final segments = await widget.api.fetchVideoSegments(plan.item.id);
    if (_canUseTools && identical(_plan, plan)) {
      setState(() => _segments = segments);
    }
  }

  VideoSegment? _activeSegment() => _canUseTools && _originalTimeline
      ? VideoSegment.at(
          _segments, _player.state.position, _player.state.duration)
      : null;

  Future<List<VideoChapter>> _readChapters() async {
    final media = _plan;
    final platform = _playback.native;
    bool current() =>
        _canUseTools && _originalTimeline && identical(media, _plan);
    if (!current() || platform == null) return const [];
    return VideoChapter.read(
      (key) => platform.getProperty(key, waitForInitialization: false),
      duration: _player.state.duration,
      isCurrent: current,
    );
  }

  Future<Map<String, String>> _readDiagnostics() async {
    final alternate = _dolby;
    if (_dolbyReady && alternate != null) return _readMedia3Diagnostics(alternate);
    final state = _player.state;
    final video = state.videoParams;
    final engine = _playback.native;
    const unknown = '未报告';
    Future<String?> property(String key) async {
      if (!_canUseTools || engine == null) return null;
      try {
        final value = (await engine
                .getProperty(key, waitForInitialization: false)
                .timeout(const Duration(milliseconds: 500)))
            .trim();
        return value.isEmpty ? null : value;
      } catch (_) {
        return null;
      }
    }

    final plan = _plan;
    final hdr = MobileHdrDiagnostics.read(
      plan: plan,
      property: property,
      surface: _dolbyQualityReady && _nativeActive && !_nativeFailed
          ? MobileHdrSurfacePath.vidzerGpu
          : _mpvPqReady
              ? MobileHdrSurfacePath.mpvGpuToPq
              : _nativeActive && !_nativeFailed
                  ? MobileHdrSurfacePath.nativeDirect
                  : MobileHdrSurfacePath.flutterTexture,
    );
    final audio = MobileAudioDiagnostics.read(
      property: property,
      currentTrackCodec: state.track.audio.codec,
      originalTrackCodecs: plan?.tracks
              .where((track) => track.type == 'Audio')
              .map((track) => track.codec) ??
          const [],
    );
    final properties = await Future.wait([
      property('hwdec-current'),
      property('current-vo'),
      property('frame-drop-count'),
      property('demuxer-cache-duration'),
      property(MobileVideoCache.property),
    ]);
    final (colour, audioReadback) = await (hdr, audio).wait;
    if (!_canUseTools || !identical(plan, _plan)) return const {};
    final drops = int.tryParse(properties[2] ?? '');
    final cache = double.tryParse(properties[3] ?? '');
    final w = video.w;
    final h = video.h;
    return {
      '协商的送流方式': _deliveryLabel,
      if (_source?.hdrRoute case final hdrRoute?)
        '当前 HDR 路径': _sdrVerified
            ? '${hdrRoute.label} · 非屏幕回读'
            : _nativeActive && !_nativeFailed
                ? '${hdrRoute.label} · 屏幕输出未回读'
                : '${hdrRoute.label} · 已走通用渲染，不保证 HDR 输出',
      if (_source case final source? when source.deliveryReasons.isNotEmpty)
        '服务器请求的原因': source.deliveryReasons.join(' · '),
      '内核解码尺寸': w != null && w > 0 && h != null && h > 0 ? '$w × $h' : unknown,
      '视频编码': state.track.video.codec?.toUpperCase() ?? unknown,
      ...audioReadback.rows,
      '本次音频输出偏好': widget.audioOutput.label,
      '当前硬解': properties[0] == 'no' ? '未使用' : properties[0] ?? unknown,
      '当前渲染器': properties[1] ?? unknown,
      ...colour.rows,
      if (_mpvPqReady || _dolbyQualityReady && !_nativeFailed)
        '窗口输出': _dolbyQualityReady
            ? '本机画质处理 · ${_dolbyQuality?.outputTransfer?.toUpperCase() ?? unknown}'
            : 'SDR 转 HDR · BT.2020 PQ 10-bit',
      if (widget.hdr10Trial) 'HDR10 原片试播': '仅验证取流与播放链路，不代表屏幕在输出 HDR。',
      '渲染丢帧': drops != null && drops >= 0 ? '$drops' : unknown,
      '视频缓存策略': _videoCache.status,
      '播放器前向缓存上限': MobileVideoCache.describe(properties[4]),
      '前向缓存': cache != null && cache.isFinite && cache >= 0
          ? '${cache.toStringAsFixed(1)} 秒'
          : unknown,
      '播放速度': '${state.rate}×',
    };
  }

  Future<Map<String, String>> _readMedia3Diagnostics(MobileDolbyEngine engine) async {
    final plan = _plan;
    final display = await AndroidHdrDisplayCapabilities.read();
    if (!_canUseTools || !identical(engine, _dolby) || !identical(plan, _plan)) {
      return const {};
    }
    final state = engine.state;
    final video = state.videoParams;
    final audio = state.track.audio;
    final sourceRange = MobileHdrDiagnostics.sourceLabel(
        MobileHdrDiagnostics.selectSourceTrack(plan));
    final output = engine.audioOutputMode;
    final codec = audio.codec?.trim();
    final channels = audio.channelscount;
    final sampleRate = audio.samplerate;
    final w = video.w, h = video.h;
    return {
      '协商的送流方式': _deliveryLabel,
      if (_source case final source? when source.deliveryReasons.isNotEmpty)
        '服务器请求的原因': source.deliveryReasons.join(' · '),
      if (w != null && h != null && w > 0 && h > 0) '内核解码尺寸': '$w × $h',
      ...engine.diagnostics.values,
      if (engine.hdr10PlusConfirmed)
        'HDR10+': '已读取解码帧动态元数据 · 非屏幕回读',
      if (sourceRange != MobileHdrDiagnostics.unknown)
        '原片动态范围（Jellyfin）': sourceRange,
      if (display != null) '当前屏幕支持的 HDR 格式': display.label,
      if (codec != null && codec.isNotEmpty)
        '当前送入的音轨编码': codec.toUpperCase(),
      if (channels != null && channels > 0) '当前音轨声道（Media3）': '$channels',
      if (sampleRate != null && sampleRate > 0)
        '当前音轨采样率（Media3）': '$sampleRate Hz',
      if (output != null) '播放器音频输出（Media3）': output,
      '播放速度': '${state.rate}×',
    };
  }

  Future<MobilePlaybackSmoothness?> _readSmoothness() async {
    final plan = _plan;
    final native = _playback.native;
    if (!_canUseTools || plan == null || native == null) return null;
    final result = await MobilePlaybackSmoothness.read(property: (key) async {
      try {
        return await native
            .getProperty(key, waitForInitialization: false)
            .timeout(const Duration(milliseconds: 450));
      } catch (_) {
        return null;
      }
    });
    return _canUseTools && identical(plan, _plan) ? result : null;
  }

  Future<bool> _setCurrentAudioDelay(int ms) async {
    final plan = _plan;
    final native = _playback.native;
    if (!_canUseTools || plan == null || native == null) return false;
    const timeout = Duration(milliseconds: 500);
    return VideoAudioTiming.apply(
      ms,
      isCurrent: () => _canUseTools && identical(plan, _plan),
      write: (key, value) => native
          .setProperty(key, value, waitForInitialization: false)
          .timeout(timeout),
      read: (key) => native
          .getProperty(key, waitForInitialization: false)
          .timeout(timeout),
    );
  }

  Future<void> _restoreEpisodeTracks() async {
    bool loaded(Tracks tracks) => _audioOnly
        ? tracks.audio.any((t) => isRealTrack(t.id))
        : tracks.video.any((t) => isRealTrack(t.id));
    var tracks = _player.state.tracks;
    if (!loaded(tracks)) {
      try {
        tracks = await _player.stream.tracks
            .firstWhere(loaded)
            .timeout(const Duration(milliseconds: 900));
      } catch (_) {
        // Respect default tracks rather than holding playback for metadata.
        tracks = _player.state.tracks;
      }
    }
    if (!mounted || _leaving) return;
    final audio = _explicitAudio == null
        ? _episodeTracks.audio(tracks)
        : _explicitAudioMatch(tracks, _explicitAudio!);
    final subtitle = _episodeTracks.subtitle(tracks);
    try {
      if (audio != null) await _player.setAudioTrack(audio);
    } catch (_) {
      // The next file default is valid when a requested match is unavailable.
    }
    try {
      if (subtitle != null && mounted && !_leaving) {
        await _player.setSubtitleTrack(subtitle);
      }
    } catch (_) {
      // Do not block starting the next episode.
    }
  }

  bool get _autoplayAtEnd =>
      mounted &&
      !_leaving &&
      !_background &&
      !(_pip?.blocksAutoplay ?? false) &&
      !widget.hdr10Trial &&
      widget.item.type == 'Episode' &&
      _opened &&
      _player.state.duration > Duration.zero &&
      !_advancing &&
      !_retrying &&
      !_waitingForConnection &&
      _error == null &&
      MobileEpisodeAutoplay.atNaturalEnd(
        completed: _player.state.completed,
        healthy: _startupRecovery.decoded,
        position: _position,
        duration:
            _player.state.duration + (_source?.timelineOffset ?? Duration.zero),
      );

  Future<void> _offerNextEpisode() async {
    final series = widget.item.seriesId;
    if (!_autoplayAtEnd ||
        series == null ||
        series.isEmpty ||
        _nextEpisode != null) {
      return;
    }
    final request = ++_nextEpoch;
    final List<JellyfinItem> episodes;
    try {
      episodes = await widget.api.fetchSeriesEpisodes(series);
    } catch (_) {
      return;
    }
    if (request != _nextEpoch || !_autoplayAtEnd) return;
    final next = MobileEpisodeAutoplay.next(widget.item, episodes);
    final surface = _playbackSurface;
    if (next == null ||
        surface == null ||
        !surface.mounted ||
        ModalRoute.of(surface)?.isCurrent != true) {
      return;
    }
    setState(() {
      _nextEpisode = next;
      _nextSeconds = MobileEpisodeAutoplay.countdown;
    });
    bool canAdvance() {
      final currentSurface = _playbackSurface;
      return _autoplayAtEnd &&
          currentSurface != null &&
          currentSurface.mounted &&
          ModalRoute.of(currentSurface)?.isCurrent == true;
    }

    _nextTimer = MobileEpisodeAutoplay.startCountdown(
      current: canAdvance,
      tick: (seconds) => setState(() => _nextSeconds = seconds),
      cancelled: _cancelAutoplay,
      finished: () {
        final currentSurface = _playbackSurface;
        if (currentSurface != null && canAdvance()) {
          unawaited(_advanceEpisode(currentSurface, next));
        } else {
          _cancelAutoplay();
        }
      },
    );
  }

  void _cancelAutoplay({bool rebuild = true}) {
    _nextEpoch++;
    _nextTimer?.cancel();
    _nextTimer = null;
    if (_nextEpisode == null) return;
    if (rebuild && mounted) {
      setState(() => _nextEpisode = null);
    } else {
      _nextEpisode = null;
    }
  }

  Future<void> _chooseEpisode(BuildContext surface, MobilePlayerAnchor? anchor) async {
    final id = widget.item.seriesId;
    if (!_canUseTools || id == null || id.isEmpty) return;
    _cancelAutoplay();
    final next = await showMobileEpisodes(
      surface,
      episodes: widget.api.fetchSeriesEpisodes(id),
      activeId: widget.item.id,
      anchor: anchor,
    );
    if (next == null || !surface.mounted || !_canUseTools) return;
    await _advanceEpisode(surface, next);
  }

  Future<void> _changeDecoder(MobileDecoderChoice target, {String? edition}) async {
    if (_advancing || _leaving || _background) return;
    if (target == widget.decoderChoice && _actualDecoder == target && _error == null) {
      return;
    }
    _advancing = true;
    final current = _position;
    final resume = _source == null
        ? (widget.decoderResume ?? widget.item.resumeAt)
        : current;
    final fullscreen = _videoFullscreen;
    final settled = _leave();
    await settled.timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(MobilePlaybackExitResult(
        settled,
        decoderChoice: target,
        resumeAt: resume,
        mediaSourceId: edition ?? _source?.plan.mediaSourceId ?? widget.decoderMediaSourceId,
        episodeTracks: _episodeTracks,
        continueFullscreen: fullscreen,
      ));
    }
  }

  Future<void> _advanceEpisode(BuildContext surface, JellyfinItem next) async {
    if (_advancing ||
        !surface.mounted ||
        !_canUseTools ||
        next.id == widget.item.id) {
      return;
    }
    _advancing = true;
    final keepFullscreen = _videoFullscreen;
    _cancelAutoplay();
    if (!_canUseTools || _background) {
      _advancing = false;
      return;
    }
    final settled = _leave();
    await settled.timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(MobilePlaybackExitResult(
        settled,
        next: next,
        episodeTracks: _episodeTracks,
        continueFullscreen: keepFullscreen,
      ));
    }
  }

  Future<void> _seekPreview(BuildContext surface) async {
    final current = _plan;
    final duration = _player.state.duration;
    if (!_canUseTools ||
        !_originalTimeline ||
        current == null ||
        duration <= Duration.zero) {
      return;
    }
    final next = await showMobileSeekPreview(
      surface,
      position: _player.state.position,
      duration: duration,
      loadSource: _loadTrickplay,
    );
    if (next != null && _canUseTools && identical(current, _plan)) {
      await _player.seek(next);
    }
  }

  Future<TrickplayPreviewSource?> _loadTrickplay() {
    final current = _plan;
    if (!_canUseTools || !_originalTimeline || current == null) {
      return Future.value();
    }
    return _trickplay ??= widget.api.fetchTrickplay(
      current.item.id,
      current.mediaSourceId,
    );
  }

  List<ExternalSubtitle> _externalSubtitles() {
    if (!_canUseTools || !_originalTimeline) return const [];
    return _plan?.externalSubtitles
            .where((subtitle) => media3SubtitleFormat(subtitle.uri) != null)
            .toList() ??
        const [];
  }

  Widget _optionsButton() => MobileVideoOptionsButton(
        readRate: () => _player.state.rate,
        setRate: (rate) async {
          if (_canUseTools) {
            _mpvAudioChanging = true;
            try {
              if (rate != 1) await _mpvDirectAudio?.clear();
              if (_canUseTools) await _player.setRate(rate);
            } finally {
              _mpvAudioChanging = false;
              unawaited(_refreshMpvAudio());
            }
          }
        },
        readChapters: _readChapters,
        readDiagnostics: _readDiagnostics,
        readMediaInfo: () => _plan,
        pictureQuality: _pictureTuning,
        readSmoothness: _readSmoothness,
        setAudioDelay: _setCurrentAudioDelay,
        currentPosition: () => _player.state.position,
        readSegment: _activeSegment,
        showSeekPreview: _originalTimeline ? _seekPreview : null,
        seekTo: (target) async {
          if (_canUseTools &&
              _originalTimeline &&
              target >= Duration.zero &&
              target <= _player.state.duration) {
            await _player.seek(target);
          }
        },
      );

  Widget _trackButton(MobileTrackKind kind) => MobileTrackButton(
        kind: kind,
        available: () => _player.state.tracks,
        selected: () => _player.state.track,
        selectAudio: (track) async {
          if (mounted && !_leaving) {
            _mpvAudioChanging = true;
            try {
              await _mpvDirectAudio?.clear();
              if (!mounted || _leaving) return;
              await _player.setAudioTrack(track);
            } finally {
              _mpvAudioChanging = false;
              unawaited(_refreshMpvAudio());
            }
            if (mounted && !_leaving) {
              _episodeTracks = _episodeTracks.withAudio(track);
            }
          }
        },
        selectSubtitle: (track) async {
          await _subtitles.useEmbedded(track);
          if (mounted && !_leaving) {
            _episodeTracks = _episodeTracks.withSubtitle(track);
          }
        },
        secondary: _originalTimeline
            ? (_playback.usingAlternate ? _media3Subtitles : _secondary)
            : null,
        serverSubtitles: _externalSubtitles,
        activeServerSubtitle: () => _subtitles.external,
        activeLocalSubtitle: () => _media3Subtitles?.primaryLocal,
        pickLocalSubtitle: _media3Subtitles == null
            ? null
            : () async {
                final controller = _media3Subtitles;
                if (controller != null) {
                  await _subtitles
                      .useLocal(() => controller.pickLocal(secondary: false));
                }
              },
        selectServerSubtitle: (subtitle) async {
          await _subtitles.useServer(subtitle, widget.api.downloadSubtitle);
          if (mounted && !_leaving && _subtitles.external == subtitle) {
            // Server attachments have file-specific identifiers; don't reuse one.
            _episodeTracks = _episodeTracks.withSubtitle(SubtitleTrack.auto());
          }
        },
      );

  Widget _playbackControls(BuildContext surface) {
    _playbackSurface = surface;
    Widget controls(bool compact) => Stack(fit: StackFit.expand, children: [
          if (_sdrPending) const ColoredBox(color: Colors.black),
          if (!compact && !_hasShownInitialPicture)
            MobileStartupBackdrop(
              artwork: CinemaArtwork(
                api: widget.api,
                item: widget.item,
                wide: true,
                width: 720,
                showFallbackIcon: false,
              ),
            ),
          MobileVideoChrome(
            player: _player,
            title: widget.item.name,
            eyebrow: _audioOnly
                ? '仅音频 · 原片'
                : widget.hdr10Trial
                ? 'HDR10 原片试播 · 屏幕输出未验证'
                : widget.item.type == 'Episode'
                    ? [widget.item.seriesName, widget.item.subtitle]
                        .whereType<String>()
                        .join('  ·  ')
                    : widget.item.subtitle,
            ready: _canUseTools,
            fullscreen: _videoFullscreen,
            playbackStatus: _playbackStatus(),
            decoderPicker: !compact && !_audioOnly && widget.videoOutput != null
                ? MobileDecoderPicker(
                    selected: _error == null ? _actualDecoder : null,
                    onSelected: (value) => unawaited(_changeDecoder(value)),
                  )
                : null,
            pictureInPicture: compact,
            gestureLevels: _gestureLevels,
            gestureCurrent: _gestureLevels == null
                ? null
                : () =>
                    _gesturesCurrent &&
                    surface.mounted &&
                    ModalRoute.of(surface)?.isCurrent == true,
            enterPictureInPicture:
                _canEnterPip ? () => unawaited(_enterPip(surface)) : null,
            back: () => unawaited(Navigator.of(surface).maybePop()),
            toggleFullscreen: _toggleVideoFullscreen,
            activeSegment: _activeSegment,
            secondaryText: !_playback.usingAlternate ? _secondary?.text : null,
            loadPreview: _originalTimeline ? _loadTrickplay : null,
            tools: [
              if (!widget.hdr10Trial &&
                  widget.item.seriesId?.isNotEmpty == true)
                Builder(builder: (button) => IconButton(
                  tooltip: '选集',
                  icon: const Icon(Icons.playlist_play_rounded),
                  onPressed: () => unawaited(_chooseEpisode(
                    surface, MobilePlayerAnchor.capture(button))),
                )),
              _trackButton(MobileTrackKind.audio),
              if (!_audioOnly) _trackButton(MobileTrackKind.subtitle),
              _optionsButton(),
            ],
          ),
          if (!compact && _outputCanBeObserved)
            MobileOutputBadge(controller: _outputBadge),
          if (_nextEpisode case final next? when !compact)
            MobileNextEpisodeOverlay(
              next: next,
              seconds: _nextSeconds,
              playNow: () => unawaited(_advanceEpisode(surface, next)),
              cancel: _cancelAutoplay,
            ),
        ]);
    final compact = _pip?.compact;
    return compact == null
        ? controls(false)
        : ValueListenableBuilder<bool>(
            valueListenable: compact,
            builder: (_, small, __) => controls(small),
          );
  }

  Widget? _playbackStatus() {
    final loading = _startingPlayback;
    final recovering = _retrying || _startupRecovery.pending;
    final reconnecting = (_waitingForConnection || _media3Recovering) &&
        _player.state.buffering;
    if (_error == null && !loading && !recovering && !reconnecting) return null;
    return MobileVideoStatus(
      onStartupBackdrop: !_hasShownInitialPicture,
      error: _error,
      loading: loading,
      hasSource: _source != null,
      recovering: recovering,
      reconnecting: reconnecting,
      connectionTakingLong: _connectionTakingLong,
    );
  }

  @override
  Widget build(BuildContext context) => MobilePlaybackExit(
        finish: _leave,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (_dolbyVisible) ...[
                MobileDolbySurface(
                  key: ValueKey(_dolbyViewGeneration),
                  softwareVideo: _media3SoftwareVideo,
                  verifyHdr10Plus: _media3VerifyHdr10Plus,
                  onReady: _dolbySurfaceReady,
                ),
                if (!_dolbyReady) const ColoredBox(color: Colors.black),
                Builder(
                    builder: (_) => KeyedSubtree(
                        key: ObjectKey(_player),
                        child: Builder(builder: _playbackControls))),
              ] else if (_nativeVisible) ...[
                MobileNativeHdrView(
                  key: ValueKey(_nativeViewGeneration),
                  aspect: _nativeAspect,
                  pq: _mpvPqRequested || _dolbyQualityAttempt,
                  onReady: _nativeViewReady,
                ),
                Builder(builder: _playbackControls),
              ] else if (_video case final video?)
                Video(
                  controller: video,
                  fit: BoxFit.contain,
                  pauseUponEnteringBackgroundMode: false,
                  subtitleViewConfiguration:
                      const SubtitleViewConfiguration(visible: false),
                  controls: (_) => Builder(builder: _playbackControls),
                )
              else
                Builder(builder: _playbackControls),
            ],
          ),
        ),
      );
}

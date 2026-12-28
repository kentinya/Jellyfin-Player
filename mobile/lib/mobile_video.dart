import 'dart:async';
import 'dart:ui' show FlutterView;

// ignore: deprecated_member_use
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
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
import 'mobile_device_video.dart';
import 'mobile_decoder_choice.dart';
import 'mobile_dolby_engine.dart';
import 'mobile_dolby_compatibility.dart';
import 'mobile_dolby_quality.dart';
import 'mobile_mpv_hdr_subtitles.dart';
import 'mobile_media3_subtitles.dart';
import 'mobile_advanced_audio.dart';
import 'mobile_lan_http.dart';
import 'mobile_playback_session.dart';
import 'mobile_picture_quality.dart';
import 'mobile_picture_shader.dart';
import 'mobile_playback_visibility.dart';
import 'mobile_playback_presentation.dart';
import 'mobile_hdr_diagnostics.dart';
import 'mobile_hdr_format.dart';
import 'mobile_network_recovery.dart';
import 'mobile_output_badge.dart';
import 'mobile_original_output.dart';
import 'mobile_software_video.dart';
import 'mobile_native_hdr.dart';
import 'mobile_episode_picker.dart';
import 'mobile_episode_autoplay.dart';
import 'mobile_playback_exit.dart';
import 'mobile_playback_smoothness.dart';
import 'mobile_refresh_rate.dart';
import 'mobile_source_policy.dart';
import 'mobile_startup_failure.dart';
import 'mobile_startup_plan.dart' hide MobileDecoderChoice;
import 'mobile_startup_timing.dart';
import 'mobile_playback_recovery.dart';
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
const mobileVideoProfile = mobileOriginalProfile;
const _playbackDiagnostics =
    bool.fromEnvironment('CINEMA_PLAYBACK_DIAGNOSTICS');

void _logPlayback(String message) => debugPrint('CinemaPlayback: $message');

class MobileVideoPage extends StatefulWidget {
  const MobileVideoPage({
    super.key,
    required this.api,
    required this.item,
    this.videoOutput,
    this.decoderChoice = MobileDecoderChoice.auto,
    this.decoderResume,
    this.decoderMediaSourceId,
    this.videoCacheMiB,
    this.audioOutput = MobileAudioOutput.pcm,
    this.hdr10Trial = false,
    this.episodeTracks = const MobileEpisodeTracks(),
    this.switchingEpisode = false,
    this.presentation,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final MobileVideoOutputSettings? videoOutput;
  final MobileDecoderChoice decoderChoice;
  final Duration? decoderResume;
  final String? decoderMediaSourceId;
  final int? videoCacheMiB;
  final MobileAudioOutput audioOutput;
  final bool hdr10Trial;
  final MobileEpisodeTracks episodeTracks;
  final bool switchingEpisode;
  final MobilePlaybackPresentation? presentation;

  @override
  State<MobileVideoPage> createState() => _MobileVideoPageState();
}

class _MobileVideoPageState extends State<MobileVideoPage>
    with WidgetsBindingObserver {
  late final _playback = MobilePlaybackSession(
    Player(
        configuration: const PlayerConfiguration(
      logLevel: _playbackDiagnostics ? MPVLogLevel.v : MPVLogLevel.warn,
    )),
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
  late final _refreshRate = MobileRefreshRate(_readEffectiveFps);

  bool get _canMatchRefreshRate =>
      widget.videoOutput?.matchRefreshRate == true &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      !widget.hdr10Trial &&
      _canUseTools &&
      _hasShownInitialPicture &&
      !_background &&
      _presentation.isFullscreen(_playbackView) &&
      (_pip?.fullSizeVisible ?? true) &&
      (_pipPlaying ||
          (_playback.requestedPlaying &&
              (_waitingForConnection || _media3Recovering))) &&
      !_player.state.completed;

  void _syncRefreshRate() => _refreshRate.setActive(_canMatchRefreshRate);

  Future<double?> _readEffectiveFps() async {
    if (!_canMatchRefreshRate) return null;
    final media3 = _dolby;
    if (_playback.usingAlternate) {
      return MobileRefreshRate.effectiveFps(
          media3?.videoFrameRate, _player.state.rate);
    }
    final native = _playback.native;
    if (native == null) return null;
    final source = _source;
    final nominal = await native
        .getProperty('container-fps', waitForInitialization: false)
        .timeout(const Duration(milliseconds: 450));
    if (!_canMatchRefreshRate ||
        !identical(source, _source) ||
        !identical(native, _playback.native)) {
      return null;
    }
    return MobileRefreshRate.effectiveFps(
        double.tryParse(nominal), _player.state.rate);
  }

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
  bool _dolbyVisible = false, _dolbyReady = false;
  bool _media3SoftwareVideo = false;
  bool _media3VerifyHdr10Plus = false;
  int? _media3CacheTargetBytes;
  int _dolbyViewGeneration = 0;
  final _visibility = MobilePlaybackVisibility();

  bool get _media3Recovering => _dolby?.recovering == true;

  Future<DolbyStartup> _tryMedia3(MobileVideoSource source,
      {required bool softwareVideo}) async {
    final verifyHdr10Plus =
        source.hdrRoute?.output == MobileHdrFormat.hdr10Plus;
    final cache = await _cacheFor(source);
    if (!mounted || _leaving || !identical(source, _source)) {
      return DolbyStartup.pageLeft;
    }
    _videoCache = cache;
    final surface = _dolbySurface = Completer<MethodChannel?>();
    setState(() {
      ++_dolbyViewGeneration;
      _media3SoftwareVideo = softwareVideo;
      _media3VerifyHdr10Plus = verifyHdr10Plus;
      _media3CacheTargetBytes = cache.targetBytes;
      _dolbyVisible = true;
    });
    final channel = await MobileStartupTiming.waitForSurface(surface);
    if (identical(_dolbySurface, surface)) _dolbySurface = null;
    if (!mounted || _leaving) return DolbyStartup.pageLeft;
    if (channel == null) return DolbyStartup.surfaceUnavailable;
    if (!await _visibility.whenVisible() || !mounted || _leaving) {
      return DolbyStartup.pageLeft;
    }
    late final MobileDolbyEngine engine;
    engine = MobileDolbyEngine(channel,
        strictSurface: true,
        expectedTransfer: switch (source.hdrRoute?.output) {
          MobileHdrFormat.hdr10 => 'pq',
          MobileHdrFormat.hlg => 'hlg',
          MobileHdrFormat.sdrBase => 'sdr',
          _ => null,
        },
        originalLocalTracks: true,
        onTrackNotice: (message) {
          if (mounted && !_leaving && identical(engine, _dolby)) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text(message)),
            );
          }
        },
        hdmiAudio: widget.audioOutput == MobileAudioOutput.hdmi,
        onRecoveryChanged: (_) {
          if (mounted && !_leaving && identical(engine, _dolby)) {
            setState(() {});
          }
        });
    _media3Subtitles = MobileMedia3Subtitles(
      engine: engine,
      current: () =>
          _canUseTools && _originalTimeline && identical(_dolby, engine),
      available: _externalSubtitles,
      primaryExternal: () => _subtitles.external,
      download: widget.api.downloadSubtitle,
    );
    _playback.attachAlternate(engine);
    _dolby = engine;
    try {
      await _openCurrentFile(source,
              stillOpening: () =>
                  identical(_dolby, engine) && _playback.usingAlternate)
          .timeout(MobileStartupTiming.openLimit);
      final result = await engine.waitForStartup(
        reportFirstFrameTimeout: true,
      );
      if (_playbackDiagnostics) {
        _logPlayback(
            'Media3 startup result=${result.name} software=$softwareVideo');
      }
      if (result != DolbyStartup.ready) return result;
      if (!mounted || _leaving) return DolbyStartup.pageLeft;
      if (!_episodeTracks.empty) await _restoreEpisodeTracks();
      if (!mounted || _leaving) return DolbyStartup.pageLeft;
      if (_background) await _player.pause();
      if (engine.terminalFailure case final failed?) return failed;
      await engine.unmute();
      if (!mounted || _leaving) return DolbyStartup.pageLeft;
      if (engine.terminalFailure case final failed?) return failed;
      setState(() {
        _dolbyReady = true;
        _hasShownInitialPicture = true;
      });
      return DolbyStartup.ready;
    } on JellyfinApiException catch (error) {
      _logPlayback('Media3 source setup failed kind=${error.kind.name}');
      return _confirmedReadFailure(error)
          ? DolbyStartup.sourceRejected
          : DolbyStartup.unsupported;
    } on Exception catch (error) {
      _logPlayback('Media3 startup failed type=${error.runtimeType}');
      return engine.terminalFailure ?? DolbyStartup.unsupported;
    }
  }

  Future<void> _releaseMedia3() async {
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
  Completer<MethodChannel?>? _nativeSurface;
  Future<MobileStartupIssue?>? _nativeOpening;
  bool _nativeVisible = false, _nativeActive = false;
  bool _mpvSdrToHdr = false;
  int _nativeViewGeneration = 0;
  bool _dolbyQualityReady = false;
  bool _dolbyQualityAttempt = false;
  MobileDolbyQuality? _dolbyQuality;
  MobileStartupIssue? _mpvStartupIssue;
  bool get _mpvSurfaceReady =>
      _dolbyQualityReady && _nativeActive && !_nativeFailed;
  bool get _mpvNativeHdrSubtitles =>
      !_dolbyVisible &&
      _nativeVisible &&
      _nativeActive &&
      !_nativeFailed &&
      _dolbyQualityReady &&
      _dolbyQuality?.nativeHdrSubtitles == true;
  bool _nativeFailed = false;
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
        final preferSoftware =
            widget.decoderChoice == MobileDecoderChoice.software;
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

  MobilePictureQuality? _picture;
  Timer? _pictureExtentDebounce;
  StreamSubscription<VideoParams>? _pausedTextureSizeStream;
  static const _textureChannel =
      MethodChannel('com.alexmercerind/media_kit_video');

  bool get _nativeFilteredPicture =>
      _mpvSurfaceReady && _dolbyQuality?.filtersEnabled == true;

  bool get _picturePathCurrent =>
      !_disposeStarted &&
      _canUseTools &&
      !_dolbyVisible &&
      (_nativeFilteredPicture || (!_nativeVisible && _video != null)) &&
      _playback.native != null &&
      !(_pip?.blocksAutoplay ?? false) &&
      !widget.hdr10Trial;

  bool get _pictureCurrent => _picturePathCurrent && !_background;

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
    Future<String> read(String key) => native
        .getProperty(key, waitForInitialization: false)
        .timeout(const Duration(milliseconds: 450));
    return _picture ??= MobilePictureQuality(
      current: () => _pictureCurrent && identical(_playback.native, native),
      read: read,
      write: (key, value) => native
          .setProperty(key, value, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450)),
      originalSize: _originalTextureSize,
      targetSize: _desiredTextureSize,
      resize: _resizePictureTexture,
      renderer: _nativeFilteredPicture ? 'libmpv' : 'gpu',
      resizeTexture: !_nativeFilteredPicture,
      // Android's document picker can return just before the resume event.
      shaderCurrent: () =>
          _picturePathCurrent && identical(_playback.native, native),
      changeShader: defaultTargetPlatform != TargetPlatform.android
          ? null
          : (path, enabled) => changeMobilePictureShader(
                path: path,
                enabled: enabled,
                read: read,
                command: (args) => native
                    .command(args, waitForInitialization: false)
                    .timeout(const Duration(milliseconds: 450)),
              ),
      onShaderFailure: (result) {
        if (!mounted || _leaving) return;
        final removed = result == MobilePictureResult.applied;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(removed
              ? 'Shader 渲染失败，已停用 Shader，保留极致档'
              : '未能确认 Shader 已停用，可重新打开视频'),
        ));
      },
    );
  }

  @override
  void didChangeMetrics() {
    _syncRefreshRate();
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

  void _nativeLost() {
    if (!mounted || _leaving || !_nativeVisible) return;
    _nativeFailed = true;
    if (!_nativeActive) return; // Startup handles failures before first frame.
    unawaited(_player.pause().catchError((Object _) {}));
    setState(() => _error = '原生显示窗口已断开，请返回后重开。');
  }

  void _returnToForeground() {
    _background = false;
    _visibility.show();
    unawaited(_dolby?.setForeground(true).catchError((Object _) {}));
  }

  late final _presentation =
      widget.presentation ?? MobilePlaybackPresentation();
  FlutterView? _playbackView;
  Future<void>? _entrance;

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
  final _playbackRecovery = MobilePlaybackRecovery();
  Timer? _retryDelay, _retryDeadline;
  bool _retrying = false, _openingSoftware = false;
  bool _hardwareWasActive = false;
  bool _readingActualDecoder = false;
  MobileDecoderChoice? _actualDecoder;
  Duration? _decodeResumeAnchor;
  ExternalSubtitle? _restoreAfterSoftware;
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
  Future<MobileVideoCache>? _networkVideoCache;
  PlaybackPlan? get _plan => _source?.plan;
  String get _reportMethod => _source?.reportMethod ?? 'DirectPlay';
  List<VideoSegment> _segments = const [];
  Future<TrickplayPreviewSource?>? _trickplay;

  // Only the direct file timeline can safely reuse original chapter/segment times.
  bool get _originalTimeline => _source != null;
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
      !_retrying &&
      !_waitingForConnection &&
      !_media3Recovering &&
      !(_nativeVisible && _nativeFailed) &&
      _error == null;

  bool get _outputCanBeObserved =>
      _outputHasPicture &&
      _badgePictureSource != null &&
      identical(_badgePictureSource, _source);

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
      if (_outputHasPicture &&
          source != null &&
          !identical(_pendingBadgePictureSource, source)) {
        unawaited(_armOutputBadgeAfterPicture(source));
      }
      return;
    }
    if (!_outputCanBeObserved || _readingOutput) return;
    if (_mpvSurfaceReady) {
      _outputBadge.observe(MobileOutputSignal.fromTransfer(
        _dolbyQuality?.outputTransfer,
      ));
      return;
    }
    final alternate = _dolby;
    if (_dolbyReady && alternate != null) {
      _outputBadge.observe(MobileOutputSignal.fromTransfer(
        alternate.outputTransfer,
        nativeDolby:
            alternate.dolbyDecoderConfirmed && !alternate.hdr10BaseConfirmed,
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

  bool get _awaitingFirstFrame =>
      !_firstTextureFrame && !_nativeActive && !_dolbyReady;

  bool get _startingPlayback => !_opened || _awaitingFirstFrame;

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
      (!_dolbyQualityAttempt || _mpvSdrToHdr) &&
      mobilePipCanEnter(
        path: _pipPath,
        ready: _canUseTools && !widget.hdr10Trial,
        textureDecoded: _playbackRecovery.decoded,
        nativeVerified: _nativeActive && !_nativeFailed,
        media3Verified: _dolbyReady &&
            (_dolby?.dolbyDecoderConfirmed == true ||
                _dolby?.hdr10BaseConfirmed == true ||
                _dolby?.hdr10PlusConfirmed == true),
        recovering: _retrying ||
            _playbackRecovery.pending ||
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
            !await (_dolbyQuality?.hasLiveSurface() ?? Future.value(false))) {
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
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        _gestureLevels =
            AndroidVideoGestureLevels(current: () => _gesturesCurrent);
      }
      _pip = MobileVideoPip(
        onBackground: _pauseInBackground,
        onVisible: _returnToForeground,
        onFullSize: _syncRefreshRate,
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
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.of(context);
    _playbackView = view;
    if (_entrance != null) return;
    _entrance = widget.hdr10Trial
        ? WidgetsBinding.instance.endOfFrame
        : _presentation.prepareEntrance(
            view,
            current: () => mounted && !_leaving && !_disposeStarted,
          );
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
      _syncRefreshRate();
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
      _syncRefreshRate();
      if (!mounted ||
          _leaving ||
          _retrying ||
          _playbackRecovery.pending ||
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
      _syncRefreshRate();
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

  bool get _canRecoverDecoderDuringPlayback =>
      _opened &&
      !widget.hdr10Trial &&
      widget.decoderChoice != MobileDecoderChoice.hardware &&
      _originalTimeline &&
      _plan?.videoTrack?.isHdr == false;

  void _onDecoderLog(PlayerLog log) {
    if (isMobilePictureShaderFailure(log.prefix, log.level, log.text)) {
      _picture?.reportShaderFailure();
    }
    if (!_opened &&
        _nativeVisible &&
        !_nativeActive &&
        (log.level == 'error' || log.level == 'fatal')) {
      _recordMpvStartupIssue(log.text);
    }
    if (_playbackDiagnostics && !_playback.usingAlternate) {
      final prefix =
          MobileDolbyQuality.startupStateValue(log.prefix.replaceAll('/', '.'));
      final decoder = RegExp(r'Selected (?:codec|decoder): ([A-Za-z0-9_:-]+)')
          .firstMatch(log.text)
          ?.group(1);
      if (decoder != null) {
        _logPlayback('libmpv decoder-selected driver=$decoder');
      } else if (log.level == 'error' || log.level == 'fatal') {
        _logPlayback('libmpv log prefix=$prefix level=${log.level} '
            'positionMs=${_player.state.position.inMilliseconds} '
            'message=${_mpvDiagnosticText(log.text)}');
      }
    }
    if (MobileNetworkRecovery.engineRetry(log.prefix, log.text)) {
      _beginConnectionWait();
    }
  }

  void _onPlayerError(String message) {
    if (!mounted || _leaving) return;
    if (_playback.native case final engine? when _playbackDiagnostics) {
      _logPlayback('libmpv player-error '
          'positionMs=${_player.state.position.inMilliseconds} '
          'completed=${_player.state.completed} '
          'message=${_mpvDiagnosticText(message)}');
      unawaited(_logMpvErrorState(engine));
    }
    // The configured startup owns Media3's terminal result and its one
    // handover. Do not expose a transient error from the first attempt.
    if (!_opened && _playback.usingAlternate) return;
    if (_dolbyReady && message == mobileDolbyAudioError) {
      // Keep playback controls usable so another embedded track can be selected.
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text(mobileDolbyAudioError)));
      return;
    }
    if (_nativeVisible && !_nativeActive && _nativeOpening != null) {
      _recordMpvStartupIssue(message);
      return;
    }
    if (MobileNetworkRecovery.transientFailure(message) &&
        _beginConnectionWait()) {
      return;
    }
    final wasWaitingForConnection = _waitingForConnection;
    if (wasWaitingForConnection) _clearConnectionWait();

    final network = MobilePlaybackRecovery.networkFailure(message);
    if (_nativeActive &&
        !_canRecoverDecoderDuringPlayback &&
        !network &&
        MobilePlaybackRecovery.looksLikeHardwareFailure(message)) {
      _nativeLost();
      return;
    }
    if (!network &&
        _opened &&
        !_background &&
        !_networkErrorShown &&
        !wasWaitingForConnection &&
        _hardwareWasActive &&
        _canRecoverDecoderDuringPlayback &&
        _playbackRecovery.observeRuntimeError(message)) {
      unawaited(_armRuntimeRecovery(_player.state.position));
      return;
    }
    if (_playbackRecovery.pending || _retrying) {
      if (!network) return;
      _retryDelay?.cancel();
      _retryDeadline?.cancel();
      _playbackRecovery.cancelPending();
    }
    setState(() {
      _retrying = false;
      _networkErrorShown = network;
      _decoderErrorShown =
          MobilePlaybackRecovery.looksLikeHardwareFailure(message);
      _error = network ? '无法读取视频，请检查服务器连接或登录状态。' : '无法播放当前片源，请尝试其他影片或播放策略。';
    });
  }

  Future<void> _logMpvErrorState(NativePlayer engine) async {
    final fields = ['time-pos', 'eof-reached', 'cache-speed', 'core-idle'];
    final values = await Future.wait([
      for (final field in fields)
        _readMpvStartupProperty(engine, field)
            .then(MobileDolbyQuality.startupStateValue),
    ]);
    if (!mounted || _leaving || !identical(engine, _playback.native)) return;
    final state = [
      for (var i = 0; i < fields.length; i++) '${fields[i]}=${values[i]}',
    ].join(' ');
    _logPlayback('libmpv player-error state $state');
  }

  static String _mpvDiagnosticText(String message) {
    if (RegExp(
      r'authorization|x-(?:emby|mediabrowser)-token|api[_-]?key|password|cookie|bearer',
      caseSensitive: false,
    ).hasMatch(message)) {
      return '[已隐藏认证信息]';
    }
    final redacted = message
        .replaceAll(
            RegExp(r'''\b[a-z][a-z0-9+.-]*://[^\s'"<>]+''',
                caseSensitive: false),
            '[地址]')
        .replaceAll(RegExp(r'''(?:^|\s)/[^\s'"<>]+'''), ' [路径]')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return redacted.length <= 400 ? redacted : redacted.substring(0, 400);
  }

  void _recordMpvStartupIssue(String message) {
    final issue = MobileDolbyQuality.confirmedPlayerFailure(message);
    if (issue == null ||
        _mpvStartupIssue?.kind == MobileStartupFailure.readError) {
      return;
    }
    _mpvStartupIssue = issue;
    if (issue.kind == MobileStartupFailure.readError) _nativeFailed = true;
  }

  bool _beginConnectionWait() {
    if (!mounted ||
        _leaving ||
        _background ||
        !_rangeReconnect ||
        !_opened ||
        !_playbackRecovery.decoded ||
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
    if (_playbackRecovery.pending && !_openingSoftware) return;
    final firstFrame = !_playbackRecovery.decoded;
    if (firstFrame) unawaited(_readLiveHardwareDecoder());
    final waited = _playbackRecovery.pending;
    _playbackRecovery.decodedFrame();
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
    if (!mounted || _leaving || _background || !_playbackRecovery.pending) {
      return;
    }
    _retryDelay = Timer(
        const Duration(milliseconds: 800),
        () => unawaited(_restoreRuntimeDecoder(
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
          : native == null
              ? null
              : switch ((await native
                      .getProperty('hwdec-current',
                          waitForInitialization: false)
                      .timeout(const Duration(milliseconds: 450)))
                  .trim()
                  .toLowerCase()) {
                  'mediacodec' ||
                  'mediacodec-copy' =>
                    MobileDecoderChoice.hardware,
                  'no' => MobileDecoderChoice.software,
                  _ => null,
                };
      if (_outputHasPicture &&
          identical(source, _source) &&
          identical(native, _playback.native) &&
          identical(alternate, _dolbyReady ? _dolby : null) &&
          actual != null &&
          actual != _actualDecoder) {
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
    if (native == null || !_canRecoverDecoderDuringPlayback) return;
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
      {bool startPaused = false,
      Duration? resumeAt,
      MobileLanReadTrace? lanTrace,
      bool Function()? stillOpening}) async {
    _refreshRate.setActive(false);
    if (_playbackDiagnostics) {
      final codec = MobileDolbyQuality.startupStateValue(
          source.plan.videoTrack?.codec ?? '');
      final container =
          MobileDolbyQuality.startupStateValue(source.plan.container ?? '');
      _logPlayback(
          'open engine=${_playback.usingAlternate ? "Media3" : "libmpv"} '
          'codec=$codec container=$container delivery=${source.delivery.name}');
    }
    bool current() =>
        mounted &&
        !_leaving &&
        identical(source, _source) &&
        stillOpening?.call() != false;
    final media = await MobileLanMedia.resolveVideo(widget.api, source.url,
        trace: lanTrace,
        relayHttpsOriginal: !widget.hdr10Trial && _playback.native != null);
    if (!current()) return;
    if (_playback.native case final native?) {
      if (widget.videoCacheMiB != null) {
        bool currentEngine() => current() && identical(native, _playback.native);
        final cache = await _cacheFor(source);
        final applied = await cache.applyToMpv(
          isCurrent: currentEngine,
          read: (key) => native.getProperty(key, waitForInitialization: false),
          write: (key, value) =>
              native.setProperty(key, value, waitForInitialization: false),
        );
        if (!currentEngine()) return;
        _videoCache = applied;
      }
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
    if (!current()) return;
    await _playback.openSource(
      url: media.url,
      start: resumeAt ?? source.engineStart,
      headers: media.headers,
      dolbyProfile: source.hdrRoute?.output.dolbyProfile,
      hdr10Base: source.hdrRoute?.media3Hdr10Base == true,
      hdr10PlusCodec: source.hdrRoute?.output == MobileHdrFormat.hdr10Plus
          ? mobileHdrCodec(source.plan.videoTrack!)
          : null,
      diagnoseVideo: _playbackDiagnostics ||
          source.plan.videoTrack?.codec?.trim().toLowerCase() == 'vc1',
      lanRelay: media.relay,
      singleHttpsOriginal: !widget.hdr10Trial &&
          media.url.scheme == 'https' &&
          !isLanManifest(media.url),
      play: !_background && !startPaused,
    );
  }

  Future<void> _restoreRuntimeDecoder(
      {required Duration failedAt,
      required String? failedRenderSignature}) async {
    final source = _source;
    final native = _playback.native;
    bool current() =>
        mounted &&
        !_leaving &&
        !_background &&
        identical(source, _source) &&
        _canRecoverDecoderDuringPlayback;
    if (source == null ||
        native == null ||
        !current() ||
        !_playbackRecovery.pending) {
      _playbackRecovery.cancelPending();
      return;
    }
    try {
      final currentRender = failedRenderSignature == null
          ? null
          : await _rendererFrameSignature();
      if (!current() || !_playbackRecovery.pending) return;
      final framesResumed = currentRender != null &&
          currentRender != failedRenderSignature &&
          _player.state.position > failedAt + const Duration(milliseconds: 250);
      if (framesResumed) {
        setState(_playbackRecovery.decodedFrame);
        return;
      }
      final waitingForNetworkCache = (await native.getProperty(
            'paused-for-cache',
            waitForInitialization: false,
          ))
              .trim() ==
          'yes';
      if (!current() || !_playbackRecovery.pending) return;
      if (waitingForNetworkCache) {
        setState(_playbackRecovery.cancelPending);
        return;
      }
      final software = await MobileSoftwareVideo.probe(_playback.primary);
      if (!current() || !_playbackRecovery.pending) return;
      if (!software.acceptsManual(source.plan.videoTrack!)) {
        _recoveryFailed();
        return;
      }
      final configured = (await native.getProperty(
        'options/hwdec',
        waitForInitialization: false,
      ))
          .trim();
      final wasPaused =
          (await native.getProperty('pause', waitForInitialization: false))
                  .trim() ==
              'yes';
      if (!current() || !_playbackRecovery.takeRetry()) return;
      if (configured.isEmpty || configured == 'no') {
        _recoveryFailed();
        return;
      }
      _decodeResumeAnchor = failedAt;
      _restoreAfterSoftware = _subtitles.external;
      _cancelAutoplay();
      setState(() {
        _retrying = true;
        _error = null;
      });
      // This player's setting is not persisted or shared. The same
      // negotiated source and resume point are used, with no server renegotiation.
      final started = await MobilePlaybackRecovery.restartSameOriginal(
        source: source,
        stillCurrent: () => current() && _retrying,
        stop: _player.stop,
        selectSoftwareAndReadBack: () async {
          await native.setProperty('options/hwdec-software-fallback', 'yes',
              waitForInitialization: false);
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
              startPaused: keepTracks || wasPaused, resumeAt: failedAt);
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
    } on Exception catch (error) {
      _logPlayback(
          'libmpv runtime decoder recovery failed type=${error.runtimeType}');
      if (mounted && !_leaving && !_networkErrorShown) _recoveryFailed();
    }
  }

  void _recoveryFailed() {
    if (!mounted || _leaving) return;
    _playbackRecovery.cancelPending();
    setState(() {
      _retrying = false;
      // A late frame can still clear the recovery notice.
      _decoderErrorShown = true;
      _error = '播放中切换解码后仍未恢复。';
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
    final original = await negotiateMobileOriginal(widget.api, widget.item,
        mediaSourceId: widget.decoderMediaSourceId,
        resumeAt: widget.decoderResume);
    bool current() => mounted && !_leaving && !_disposeStarted;
    await _entrance;
    if (!current()) return;
    _source = original;
    final video = original.plan.videoTrack;
    if (video == null) throw const JellyfinApiException('原片未报告视频轨。');
    const hdrCaps = AndroidHdrFormatCapabilities();
    const videoCaps = AndroidVideoCapabilities();
    final ordinarySdr = !video.isHdr && !video.isDolbyVision;
    final displays = await hdrCaps.displayTypes();
    if (!mounted || _leaving) return;
    if (settings.sdrToHdr &&
        ordinarySdr &&
        !displays.contains(MobileHdrFormat.hdr10.displayType)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('当前屏幕不支持 PQ，继续以 SDR 播放。')),
      );
    }
    Future<MobileSoftwareVideo>? mpvSoftware;
    Future<MobileSoftwareVideo>? media3Software;
    final kind = hdrSourceKind(video);
    final base = mobileDolbyCompatibleBase(kind) ??
        (kind == null ? null : mobileSdrToneMapBase(kind));
    final plan = MobileStartupPlan<(MobileOriginalOutput, Set<int>)>(
      choice: widget.decoderChoice,
      pictureProcessing: settings.pictureProcessing,
      current: current,
      onSoftwareRetry: () => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('改用软解重试')),
      ),
      select: (player, software) async {
        if (!await _visibility.whenVisible() || !current()) return null;
        final displays = await hdrCaps.displayTypes();
        if (player == MobileStartupPlayer.media3) {
          final output = await media3OriginalOutput(
            video,
            displays: displays,
            convertSdr: settings.sdrToHdr,
            software: software,
            supportsMedia3Software: (format) async {
              if (format != null) {
                return hdrCaps.supports(format, video, software: true);
              }
              final inventory =
                  await (media3Software ??= MobileSoftwareVideo.probeMedia3());
              return inventory.acceptsManual(video);
            },
            supportsHardwareVideo: () => videoCaps.supportsHardware(video),
            supportsHardwareHdr: (format) => hdrCaps.supports(format, video),
          );
          return output == null ? null : (output, displays);
        }

        final supported = software
            ? (await (mpvSoftware ??=
                    MobileSoftwareVideo.probe(_playback.primary)))
                .acceptsManual(video)
            : (base != null &&
                    base != MobileHdrFormat.sdrBase &&
                    await hdrCaps.supports(base, video)) ||
                await videoCaps.supportsHardware(video);
        if (!supported) return null;
        final output = mpvOriginalOutput(video,
            displays: displays,
            convertSdr: settings.sdrToHdr,
            software: software);
        return output == null ? null : (output, displays);
      },
      start: (player, software, selected) async {
        final (output, displays) = selected;
        final source = original.withHdrRoute(output.hdr);
        _source = source;
        if (_playbackDiagnostics) {
          _logPlayback('original route=${player.label} software=$software '
              'output=${output.hdr?.output.wire ?? (output.sdrToHdr ? "pq" : "sdr")}');
        }
        if (player == MobileStartupPlayer.media3) {
          try {
            final opening =
                _dolbyOpening = _tryMedia3(source, softwareVideo: software);
            return media3StartupIssue(await opening);
          } finally {
            if (current() &&
                !_dolbyReady &&
                (_dolby != null || _dolbyVisible)) {
              await _releaseMedia3();
            }
          }
        }
        final opening = _tryMpv(
          source,
          software: software,
          sdrToHdr: output.sdrToHdr,
          applyFilters: settings.pictureProcessing,
          displays: displays,
          hdrPeakOverrideNits: settings.hdrPeakOverrideNits,
        );
        _nativeOpening = opening;
        return opening;
      },
    );
    final failure = await plan.run();
    if (!current() || failure?.kind == MobileStartupFailure.pageLeft) return;
    if (failure != null) {
      throw JellyfinApiException(plan.describeFailure(failure));
    }
    await _finishOpening(_source!);
  }

  Future<MobileStartupIssue?> _tryMpv(
    MobileVideoSource source, {
    required bool software,
    required bool sdrToHdr,
    required bool applyFilters,
    required Set<int> displays,
    required int? hdrPeakOverrideNits,
  }) async {
    final engine = _playback.native;
    if (engine == null) {
      return (
        kind: MobileStartupFailure.outputChainUnavailable,
        message: '未取得 libmpv 播放器'
      );
    }
    _mpvStartupIssue = null;
    if (!_rangeReconnect &&
        MobileNetworkRecovery.supports(source.url,
            original: true, trial: false)) {
      _rangeReconnect = await MobileNetworkRecovery.configure(
        read: (key) => engine.getProperty(key, waitForInitialization: false),
        write: (key, value) => engine.setProperty(
          key,
          value,
          waitForInitialization: false,
        ),
        current: () => mounted && !_leaving && identical(source, _source),
      );
    }
    if (!mounted || _leaving) {
      return (kind: MobileStartupFailure.pageLeft, message: '已离开播放页');
    }
    final trace = MobileLanReadTrace();
    MobileStartupIssue? issue;
    try {
      issue = await _tryMpvOutput(source,
          applyFilters: applyFilters,
          software: software,
          sdrToHdr: sdrToHdr,
          displays: displays,
          hdrPeakOverrideNits: hdrPeakOverrideNits,
          lanTrace: trace);
    } on Exception catch (error) {
      _logPlayback('libmpv startup failed type=${error.runtimeType}');
      issue = (
        kind: MobileStartupFailure.decoderOrNoFrame,
        message: '起播异常（${error.runtimeType}）'
      );
    }
    if (issue == null) return null;

    // Cancel pending opens before collecting diagnostics or detaching.
    _nativeFailed = true;
    issue = await _mpvFailureDetails(engine, trace, issue);
    final detached = await (_dolbyQuality?.close() ?? Future.value(true));
    if (detached) _dolbyQuality = null;
    if (mounted && !_leaving) {
      setState(() {
        _nativeVisible = false;
        _dolbyQualityAttempt = false;
        _nativeFailed = false;
      });
    }
    if (detached) return issue;
    return (
      kind: issue.kind == MobileStartupFailure.readError
          ? MobileStartupFailure.readError
          : MobileStartupFailure.surfaceUnavailable,
      message: '${issue.message}\n无法关闭 libmpv 渲染窗口。'
    );
  }

  Future<void> _openMpvStartupFile(
    MobileVideoSource source, {
    required bool startPaused,
    required MobileLanReadTrace? trace,
  }) async {
    try {
      await _openCurrentFile(source,
              startPaused: startPaused,
              lanTrace: trace,
              stillOpening: () => _nativeCurrent)
          .timeout(MobileStartupTiming.openLimit);
    } on JellyfinApiException catch (error) {
      if (_confirmedReadFailure(error)) {
        _mpvStartupIssue =
            (kind: MobileStartupFailure.readError, message: '无法读取当前原片');
      }
      rethrow;
    }
  }

  bool _confirmedReadFailure(JellyfinApiException error) =>
      error.kind == JellyfinFailureKind.network ||
      error.kind == JellyfinFailureKind.unauthorized ||
      error.statusCode != null && error.statusCode! >= 400;

  Future<MobileStartupIssue> _mpvFailureDetails(
    NativePlayer engine,
    MobileLanReadTrace? trace,
    MobileStartupIssue fallback,
  ) async {
    final details = await Future.wait([
      for (final key in [
        'hwdec-current',
        'core-idle',
        'paused-for-cache',
        'demuxer-cache-time',
        'video-params/pixelformat',
        'video-out-params/pixelformat',
        'cache-speed',
        'eof-reached',
      ])
        _readMpvStartupProperty(engine, key)
            .then(MobileDolbyQuality.startupStateValue),
    ]);
    if (_mpvStartupIssue case final issue?
        when issue.kind == MobileStartupFailure.readError) {
      fallback = issue;
    } else if (trace?.upstreamReadFailed == true) {
      fallback = (kind: MobileStartupFailure.readError, message: '无法读取当前原片');
    } else if (_mpvStartupIssue case final issue?) {
      fallback = issue;
    }
    return (
      kind: fallback.kind,
      message: [
        fallback.message,
        'hwdec-current=${details[0]} · core-idle=${details[1]} '
            '· paused-for-cache=${details[2]} · demuxer-cache-time=${details[3]} '
            '· cache-speed=${details[6]} · eof-reached=${details[7]}',
        '解码像素 ${details[4]} · 输出像素 ${details[5]}',
        if (trace != null && trace.requests > 0) trace.summary,
      ].join('\n')
    );
  }

  Future<String> _readMpvStartupProperty(
      NativePlayer engine, String name) async {
    try {
      return await engine
          .getProperty(name, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450));
    } on Exception catch (error) {
      _logPlayback(
          'libmpv property unavailable name=$name type=${error.runtimeType}');
      return '';
    }
  }

  Future<MobileStartupIssue?> _tryMpvOutput(MobileVideoSource source,
      {required bool applyFilters,
      required bool software,
      required bool sdrToHdr,
      required Set<int> displays,
      required int? hdrPeakOverrideNits,
      required MobileLanReadTrace? lanTrace}) async {
    const left = (kind: MobileStartupFailure.pageLeft, message: '已离开播放页');
    final engine = _playback.native!;
    final route = source.hdrRoute;
    final compatibleBase = mobileDolbyCompatibleBase(route?.source);
    final base = compatibleBase ??
        (route == null ? null : mobileSdrToneMapBase(route.source)) ??
        MobileHdrFormat.sdrBase;
    final dolbyProfile = mobileLocalDolbyProfile(route?.source);
    final video = source.plan.videoTrack;
    final declaredBt2020Pq = dolbyProfile == null &&
        base == MobileHdrFormat.hdr10 &&
        video?.bitDepth == 10 &&
        const {'bt2020', 'bt.2020'}
            .contains(video?.colorPrimaries?.trim().toLowerCase()) &&
        MobileDolbyQuality.hasBaseTransfer(base, video?.colorTransfer ?? '');
    final displayModes = dolbyProfile != null
        ? mobileLocalDolbyDisplayModes(route!.source, displays)
        : [
            switch (route?.output) {
              MobileHdrFormat.hdr10 => 'pq',
              MobileHdrFormat.hlg => 'hlg',
              _ => 'sdr',
            }
          ];
    final handle = await _playback.primary.handle;
    if (!mounted || _leaving) return left;
    if (!MobileDolbyQuality.hasNativeHandle(handle)) {
      return (
        kind: MobileStartupFailure.outputChainUnavailable,
        message: 'Vidzer 播放器未返回原生句柄'
      );
    }

    _nativeFailed = false;
    final surface = _nativeSurface = Completer<MethodChannel?>();
    setState(() {
      _nativeViewGeneration++;
      _nativeVisible = true;
      _dolbyQualityAttempt = true;
    });
    final channel = await MobileStartupTiming.waitForSurface(surface);
    if (identical(_nativeSurface, surface)) _nativeSurface = null;
    if (!mounted || _leaving) return left;
    if (channel == null) {
      return (
        kind: MobileStartupFailure.surfaceUnavailable,
        message: 'Android 未创建画质处理显示窗口'
      );
    }
    final quality = MobileDolbyQuality(
      channel: channel,
      handle: handle,
      read: (name) => _readMpvStartupProperty(engine, name),
      write: (name, value) => engine
          .setProperty(name, value, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 450)),
      stop: _player.stop,
      current: () => _nativeCurrent,
      onLost: _nativeLost,
      diagnostic: _playbackDiagnostics ? _logPlayback : null,
      receivedBytes: () => lanTrace?.activeReadBytes,
    );
    _dolbyQuality = quality;
    _source = source;
    // Attach before opening so a short clip can emit its track and format
    // events even if playback has ended by the time startup is checked.
    String? reportedVideoTracks;
    final trackDiagnostics = _playbackDiagnostics
        ? engine.stream.tracks.listen((tracks) {
            final codecs = tracks.video
                .where((track) => isRealTrack(track.id))
                .map((track) =>
                    MobileDolbyQuality.startupStateValue(track.codec ?? ''))
                .join(',');
            if (codecs != reportedVideoTracks) {
              reportedVideoTracks = codecs;
              _logPlayback('libmpv video-tracks=[$codecs]');
            }
          })
        : null;
    final formatDiagnostics = _playbackDiagnostics
        ? engine.stream.videoParams.listen((params) {
            if ((params.w ?? 0) > 0 && (params.h ?? 0) > 0) {
              _logPlayback('libmpv video-params size=${params.w}x${params.h} '
                  'pixel=${MobileDolbyQuality.startupStateValue(params.pixelformat ?? '')}');
            }
          })
        : null;
    final selectionDiagnostics = _playbackDiagnostics
        ? engine.stream.track.listen((track) {
            final selected =
                MobileDolbyQuality.startupStateValue(track.video.id);
            final codec =
                MobileDolbyQuality.startupStateValue(track.video.codec ?? '');
            _logPlayback('libmpv video-selected id=$selected codec=$codec');
          })
        : null;
    final pictureOptions = applyFilters
        ? MobilePicturePreset.balanced.mpvOptions
        : const <String, String>{};
    final issue = await quality.start(base, pictureOptions, () async {
      final restore = !_episodeTracks.empty;
      await _openMpvStartupFile(source, startPaused: restore, trace: lanTrace);
      if (restore && _nativeCurrent) {
        await _restoreEpisodeTracks();
        if (!_background && _nativeCurrent) await _player.play();
      }
    },
        gpuNext: true,
        sdrToHdr: sdrToHdr,
        hdrPeakOverrideNits: hdrPeakOverrideNits,
        dolbyProfile: dolbyProfile,
        displayModes: displayModes,
        localDolbyProcessing:
            route?.localProcessed == true && dolbyProfile != null,
        software: software,
        compatibleDolbyBase: compatibleBase,
        declaredBt2020Pq: declaredBt2020Pq,
        verifyInputTransfer: dolbyProfile == null &&
            const {MobileHdrFormat.hdr10, MobileHdrFormat.hlg}
                .contains(base)).whenComplete(() async {
      await trackDiagnostics?.cancel();
      await formatDiagnostics?.cancel();
      await selectionDiagnostics?.cancel();
    });
    if (issue == null && _nativeCurrent) {
      setState(() {
        if (dolbyProfile != null && route != null) {
          final actualOutput = switch (quality.outputTransfer) {
            'pq' => MobileHdrFormat.hdr10,
            'hlg' => MobileHdrFormat.hlg,
            _ => MobileHdrFormat.sdrBase,
          };
          if (actualOutput != route.output || quality.usedCompatibleBase) {
            _source = source.withHdrRoute(MobileHdrRoute(
              route.source,
              actualOutput,
              localProcessed: !quality.usedCompatibleBase,
              toneMapToSdr:
                  quality.usedCompatibleBase && compatibleBase != actualOutput,
            ));
          }
        }
        _nativeActive = true;
        _dolbyQualityReady = true;
        _mpvSdrToHdr = sdrToHdr;
        _hasShownInitialPicture = true;
      });
      return null;
    }
    return issue ??
        (kind: MobileStartupFailure.surfaceUnavailable, message: '画质渲染窗口已丢失');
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
    unawaited(_readLiveHardwareDecoder());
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
    _syncRefreshRate();
    if (widget.hdr10Trial) return;
    if (_player.state.playing && !_background) {
      _report.begin(plan,
          position: _position, paused: false, playMethod: _reportMethod);
    }
    _heartbeat?.cancel();
    _heartbeat = PlaybackReporter.heartbeat(() async {
      if (!_retrying) {
        _report.progress(position: _position, paused: _pausedForReport);
      }
    });
  }

  Future<void> _openHdr10Trial() async {
    _initialPlaybackDeadline = Timer(const Duration(seconds: 28), () {
      if (mounted &&
          !_leaving &&
          !_background &&
          _startingPlayback &&
          _error == null) {
        setState(() => _error = _noFirstFrame);
      }
    });
    final audio = await MobileAudioCapabilities.probe(_playback.primary);
    if (!mounted || _leaving) return;
    final source =
        await negotiateMobileHdr10Trial(widget.api, widget.item, audio: audio);
    await _entrance;
    if (!mounted || _leaving) return;
    _source = source;
    await _prepareTexture();
    if (!mounted || _leaving || _error != null) return;
    _watchTextureFirstFrame();
    await _openCurrentFile(source);
    await _finishOpening(source);
  }

  void _watchTextureFirstFrame() {
    final video = _video;
    if (video == null) return;
    unawaited(video.waitUntilFirstFrameRendered.then<void>((_) {
      if (!mounted || _leaving || !identical(_video, video)) return;
      setState(() {
        _firstTextureFrame = true;
        _hasShownInitialPicture = true;
        if (_opened && _error == _noFirstFrame) _error = null;
      });
      if (!_startingPlayback) _initialPlaybackDeadline?.cancel();
    }).catchError((Object error) {
      _logPlayback('Texture first frame failed type=${error.runtimeType}');
    }));
  }

  Future<MobileVideoCache> _cacheFor(MobileVideoSource source) {
    if (widget.videoCacheMiB == null ||
        widget.item.isAudio ||
        !const {'https', 'http'}.contains(source.url.scheme)) {
      return Future.value(MobileVideoCache.disabled);
    }
    return _networkVideoCache ??= MobileVideoCache.resolve(
      sizeMiB: widget.videoCacheMiB,
      isNetworkVideo: true,
    );
  }

  Future<void> _open() async {
    try {
      if (widget.hdr10Trial) {
        await _openHdr10Trial();
        return;
      }
      await _openConfiguredOutput(
          widget.videoOutput ?? const MobileVideoOutputSettings());
    } on JellyfinApiException catch (e) {
      if (mounted && !_leaving) setState(() => _error = e.message);
    } on TimeoutException {
      if (mounted && !_leaving) setState(() => _error = _noFirstFrame);
    } catch (error) {
      _logPlayback('Video startup failed type=${error.runtimeType}');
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
    _refreshRate.setActive(false);
    _visibility.hide();
    unawaited(_dolby?.setForeground(false).catchError((Object _) {}));
    unawaited(_gestureLevels?.restore());
    _cancelAutoplay();
    if (_waitingForConnection) _clearConnectionWait();
    _retryDelay?.cancel();
    if (_playbackRecovery.pending) setState(_playbackRecovery.cancelPending);
    unawaited(_player.pause().catchError((Object _) {}));
  }

  Future<void> _finish() {
    final previous = _exitReport;
    if (previous != null) return previous;
    _refreshRate.setActive(false);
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
      try {
        await _dolbyOpening;
      } catch (error) {
        _logPlayback(
            'Media3 startup disposal failed type=${error.runtimeType}');
      }
    }
    if (_nativeOpening != null) {
      try {
        await _nativeOpening;
      } catch (error) {
        _logPlayback(
            'libmpv startup disposal failed type=${error.runtimeType}');
      }
    }
    await _dolbyQuality?.close();
    try {
      await _player.dispose();
    } catch (error) {
      _logPlayback('Video disposal failed type=${error.runtimeType}');
    } finally {
      await _picture?.dispose();
    }
  }

  @override
  void dispose() {
    _disposeStarted = true;
    _outputBadge.dispose();
    _initialPlaybackDeadline?.cancel();
    final pending = _nativeSurface;
    _nativeSurface = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);
    final dolbyPending = _dolbySurface;
    _dolbySurface = null;
    if (dolbyPending != null && !dolbyPending.isCompleted) {
      dolbyPending.complete(null);
    }
    if (!widget.hdr10Trial && widget.presentation == null) {
      unawaited(_presentation.release());
    }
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
    if (_dolbyReady && alternate != null) {
      return _readMedia3Diagnostics(alternate);
    }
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
    final timing = AndroidDisplayTiming.read();
    final hdr = MobileHdrDiagnostics.read(
      plan: plan,
      property: property,
      surface: _mpvSurfaceReady
          ? MobileHdrSurfacePath.vidzerGpu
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
    final (colour, audioReadback, displayTiming) =
        await (hdr, audio, timing).wait;
    if (!_canUseTools || !identical(plan, _plan)) return const {};
    final drops = int.tryParse(properties[2] ?? '');
    final cache = double.tryParse(properties[3] ?? '');
    final w = video.w;
    final h = video.h;
    return {
      '协商的送流方式': _deliveryLabel,
      '播放器内核': 'mpv',
      ...displayTiming.rows,
      '当前字幕渲染': _mpvNativeHdrSubtitles
          ? 'libmpv gpu-next · ${MobileMpvHdrSubtitles.whiteNits} 尼特目标'
          : 'Flutter 文字字幕 · 未提交 HDR 亮度目标',
      if (_source?.hdrRoute case final hdrRoute?)
        '当前 HDR 路径': _nativeActive && !_nativeFailed
            ? '${hdrRoute.label} · 屏幕输出未回读'
            : '${hdrRoute.label} · 已走通用渲染，不保证 HDR 输出',
      '内核解码尺寸': w != null && w > 0 && h != null && h > 0 ? '$w × $h' : unknown,
      '视频编码': state.track.video.codec?.toUpperCase() ?? unknown,
      ...audioReadback.rows,
      '本次音频输出偏好': widget.audioOutput.label,
      '当前硬解': properties[0] == 'no' ? '未使用' : properties[0] ?? unknown,
      '当前渲染器':
          _mpvSurfaceReady ? 'libmpv · gpu-next' : properties[1] ?? unknown,
      ...colour.rows,
      if (_mpvSurfaceReady)
        '窗口输出': _mpvSdrToHdr
            ? 'SDR 转 HDR · BT.2020 PQ 10-bit'
            : '本机画质处理 · ${_dolbyQuality?.outputTransfer?.toUpperCase() ?? unknown}',
      if (_dolbyQuality?.hdrTargetPeak case final peak? when _mpvSurfaceReady)
        'HDR 渲染目标峰值（mpv）': peak.label,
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

  Future<Map<String, String>> _readMedia3Diagnostics(
      MobileDolbyEngine engine) async {
    final plan = _plan;
    final (display, timing) = await (
      AndroidHdrDisplayCapabilities.read(),
      AndroidDisplayTiming.read(),
    ).wait;
    if (!_canUseTools ||
        !identical(engine, _dolby) ||
        !identical(plan, _plan)) {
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
      if (w != null && h != null && w > 0 && h > 0) '内核解码尺寸': '$w × $h',
      ...engine.diagnostics.values,
      '视频缓存策略': _videoCache.status,
      if (_media3CacheTargetBytes case final target?)
        '播放器缓存目标（Media3）': MobileVideoCache.describe('$target'),
      ...timing.rows,
      if (engine.hdr10PlusConfirmed) 'HDR10+': '已读取解码帧动态元数据 · 非屏幕回读',
      if (sourceRange != MobileHdrDiagnostics.unknown)
        '原片动态范围（Jellyfin）': sourceRange,
      if (display != null) '当前屏幕支持的 HDR 格式': display.label,
      if (display?.luminanceLabel case final label?)
        AndroidHdrDisplayCapabilities.luminanceField: label,
      if (codec != null && codec.isNotEmpty) '当前送入的音轨编码': codec.toUpperCase(),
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
    bool loaded(Tracks tracks) => tracks.video.any((t) => isRealTrack(t.id));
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
    final audio = _episodeTracks.audio(tracks);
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
        healthy: _playbackRecovery.decoded,
        position: _position,
        duration: _player.state.duration,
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

  bool _episodePickerOpen = false;

  Future<void> _chooseEpisode(
      BuildContext surface, MobilePlayerAnchor? anchor) async {
    final id = widget.item.seriesId;
    if (_episodePickerOpen || !_canUseTools || id == null || id.isEmpty) return;
    _cancelAutoplay();
    _episodePickerOpen = true;
    final JellyfinItem? next;
    try {
      next = await showMobileEpisodes(
        surface,
        episodes: widget.api.fetchSeriesEpisodes(id),
        activeId: widget.item.id,
        anchor: anchor,
        current: () => _canUseTools && !_background,
      );
    } catch (error) {
      _logPlayback('Episode picker failed type=${error.runtimeType}');
      if (_canUseTools &&
          !_background &&
          surface.mounted &&
          ModalRoute.of(surface)?.isCurrent == true) {
        ScaffoldMessenger.maybeOf(surface)?.showSnackBar(const SnackBar(
          content: Text('未能打开选集，请稍后重试。'),
        ));
      }
      return;
    } finally {
      _episodePickerOpen = false;
    }
    if (next == null || !surface.mounted || !_canUseTools) return;
    await _advanceEpisode(surface, next);
  }

  Future<void> _changeDecoder(MobileDecoderChoice target,
      {String? edition}) async {
    if (_advancing || _leaving || _background) return;
    if (target == widget.decoderChoice && _error == null) {
      return;
    }
    _advancing = true;
    final current = _position;
    final resume = _source == null
        ? (widget.decoderResume ?? widget.item.resumeAt)
        : current;
    final settled = _leave();
    await settled.timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(MobilePlaybackExitResult(
        settled,
        decoderChoice: target,
        resumeAt: resume,
        mediaSourceId: edition ??
            _source?.plan.mediaSourceId ??
            widget.decoderMediaSourceId,
        episodeTracks: _episodeTracks,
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
    _cancelAutoplay();
    if (!_canUseTools || _background) {
      _advancing = false;
      return;
    }
    final settled = _leave();
    await settled.timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      final result = MobilePlaybackExitResult(
        settled,
        next: next,
        episodeTracks: _episodeTracks,
      );
      if (!MobileEpisodeHandoff.switchTo(context, result)) {
        Navigator.of(context).pop(result);
      }
    }
  }

  Future<void> _seekPreview(
      BuildContext surface, MobilePlayerAnchor? anchor) async {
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
      anchor: anchor,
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

  Future<void> _setPlaybackRate(double rate) async {
    // A held speed can be restored while the app is backgrounding or the
    // decoder is recovering, as long as this playback session still exists.
    if (!mounted || !_opened || _leaving) return;
    _mpvAudioChanging = true;
    try {
      if (rate != 1) await _mpvDirectAudio?.clear();
      if (mounted && !_leaving) await _player.setRate(rate);
    } finally {
      _mpvAudioChanging = false;
      unawaited(_refreshMpvAudio());
    }
  }

  Widget _optionsButton() => MobileVideoOptionsButton(
        readRate: () => _player.state.rate,
        setRate: (rate) async {
          if (_canUseTools) await _setPlaybackRate(rate);
        },
        readChapters: _readChapters,
        readDiagnostics: _readDiagnostics,
        readMediaInfo: () => _plan,
        pictureQuality: _pictureTuning,
        toneMapping: () => _canUseTools && !_dolbyVisible && _mpvSurfaceReady &&
                !widget.hdr10Trial ? _dolbyQuality?.toneMapping : null,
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
          if (!compact && !_hasShownInitialPicture)
            const MobileStartupBackdrop(),
          MobileVideoChrome(
            player: _player,
            title: widget.item.name,
            eyebrow: widget.hdr10Trial
                ? 'HDR10 原片试播 · 屏幕输出未验证'
                : widget.item.type == 'Episode'
                    ? [widget.item.seriesName, widget.item.subtitle]
                        .whereType<String>()
                        .join('  ·  ')
                    : widget.item.subtitle,
            ready: _canUseTools,
            playRequested: () => _playback.requestedPlaying,
            playbackStatus: _playbackStatus(),
            decoderPicker: !compact && !widget.hdr10Trial
                ? MobileDecoderPicker(
                    selected: widget.decoderChoice,
                    onSelected: (value) => unawaited(_changeDecoder(value)),
                  )
                : null,
            pictureInPicture: compact,
            gestureLevels: _gestureLevels,
            gestureCurrent: _gestureLevels == null
                ? null
                : () => _gesturesCurrent,
            setRate: _setPlaybackRate,
            enterPictureInPicture:
                _canEnterPip ? () => unawaited(_enterPip(surface)) : null,
            back: () => unawaited(Navigator.of(surface).maybePop()),
            activeSegment: _activeSegment,
            showFlutterCaptions: !_mpvNativeHdrSubtitles,
            secondaryText: !_playback.usingAlternate ? _secondary?.text : null,
            loadPreview: _originalTimeline ? _loadTrickplay : null,
            tools: [
              if (!widget.hdr10Trial &&
                  widget.item.seriesId?.isNotEmpty == true)
                Builder(
                    builder: (button) => IconButton(
                          tooltip: '选集',
                          icon: const Icon(Icons.playlist_play_rounded),
                          onPressed: () => unawaited(_chooseEpisode(
                              surface, MobilePlayerAnchor.capture(button))),
                        )),
              _trackButton(MobileTrackKind.audio),
              _trackButton(MobileTrackKind.subtitle),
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
    final recovering = _retrying || _playbackRecovery.pending;
    final reconnecting =
        (_waitingForConnection || _media3Recovering) && _player.state.buffering;
    if (_error == null && !loading && !recovering && !reconnecting) return null;
    return MobileVideoStatus(
      onStartupBackdrop: !_hasShownInitialPicture,
      switchingEpisode: widget.switchingEpisode && !_hasShownInitialPicture,
      error: _error,
      loading: loading,
      hasSource: _source != null,
      recovering: recovering,
      reconnecting: reconnecting,
      connectionTakingLong: _connectionTakingLong,
    );
  }

  ValueChanged<MethodChannel> _completeSurface(
          Completer<MethodChannel?>? pending) =>
      (channel) {
        if (pending != null && !pending.isCompleted) pending.complete(channel);
      };

  @override
  Widget build(BuildContext context) => MobilePlaybackExit(
        finish: _leave,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: AnnotatedRegion<SystemUiOverlayStyle>(
            // The video surface and its letterbox stay black, even in light mode.
            value: CinemaGlassPalette.dark.systemBars,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_dolbyVisible) ...[
                  MobileDolbySurface(
                    key: ValueKey(_dolbyViewGeneration),
                    softwareVideo: _media3SoftwareVideo,
                    verifyHdr10Plus: _media3VerifyHdr10Plus,
                    cacheTargetBytes: _media3CacheTargetBytes,
                    onReady: _completeSurface(_dolbySurface),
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
                    onReady: _completeSurface(_nativeSurface),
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
        ),
      );
}

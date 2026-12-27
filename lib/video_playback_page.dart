import 'dart:async';
import 'dart:io' show Platform;

import 'package:cinema_window/cinema_window.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_hdr/media_kit_hdr.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'cinema_appearance.dart';
import 'cinema_palette.dart';
import 'desktop_original_playback.dart';
import 'fullscreen_controller.dart';
import 'https_video_track_wait.dart';
import 'jellyfin_api.dart';
import 'playback_controls.dart';
import 'playback_info.dart';
import 'playback_preferences.dart';
import 'playback_probe.dart';
import 'playback_reporter.dart';
import 'queue_controller.dart';
import 'track_labels.dart';
import 'video_audio_device.dart';
import 'video_audio_timing.dart';
import 'video_buffer_profile.dart';
import 'video_audio_diagnostic.dart';
import 'video_chroma_scaling.dart';
import 'video_debanding.dart';
import 'video_dithering.dart';
import 'video_downscaling.dart';
import 'video_decode_recovery.dart';
import 'video_first_picture.dart';
import 'video_gamut_mapping.dart';
import 'video_pcm_recovery.dart';
import 'video_picture_diagnostic.dart';
import 'video_picture_geometry.dart';
import 'video_picture_preset.dart';
import 'video_picture_option.dart';
import 'video_picture_preset_store.dart';
import 'video_playback_chrome.dart';
import 'video_playback_host.dart';
import 'video_playback_loading.dart';
import 'video_playback_panels.dart';
import 'video_playback_route.dart';
import 'video_chapters.dart';
import 'video_segments.dart';
import 'video_secondary_subtitle.dart';
import 'video_trickplay.dart';
import 'video_playback_reporting.dart';
import 'video_playback_session.dart';
import 'video_tone_mapping.dart';
import 'video_tone_mapping_path.dart';
import 'video_tone_mapping_session.dart';
import 'video_upscaling.dart';
import 'windows_video_handoff.dart';

part 'video_playback_picture.dart';

const _accent = CinemaPalette.accent;
const _muted = CinemaPalette.muted;

class _NoDecodedVideoFrame implements Exception {
  const _NoDecodedVideoFrame();
}

class PlaybackPage extends StatefulWidget {
  final VideoPlaybackHost host;
  final JellyfinApi api;
  final JellyfinItem item;
  final List<JellyfinItem> queue;
  const PlaybackPage({super.key, required this.host, required this.api, required this.item,
      this.queue = const []});
  @override
  State<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends State<PlaybackPage> with WidgetsBindingObserver {
  late final VideoPlaybackHost _host = widget.host;
  late final Player player = Player(configuration: const PlayerConfiguration(libass: true));
  late final _videoAudioAccess = PlaybackPreferences.videoAudioAccess;
  String? _windowsAudioRequest;
  String? _hdmiAudioRequest;
  bool _recoveringPcm = false;

  late final _session = VideoPlaybackSession(
    initialItem: widget.item,
    refresh: (item) => widget.api.refreshPlaybackItem(item),
    negotiate: (item) => negotiateDesktopOriginal(widget.api, item),
    directPlayOnly: true,
    readPosition: () => player.state.position,
  );
  JellyfinItem get activeItem => _session.item;
  PlaybackPlan? get plan => _session.plan;
  List<PlaybackPlan> get sources => _session.sources;
  bool get stopReported => _session.closed;
  late final List<JellyfinItem> playQueue = widget.queue.isNotEmpty
      ? widget.queue : [widget.item];
  late final MusicQueueController musicQueue = MusicQueueController(
    length: playQueue.length,
    index: playQueue.indexWhere((i) => i.id == widget.item.id).clamp(0, playQueue.length - 1),
  );
  int get queueIndex => musicQueue.index;
  bool advancing = false;
  late final VideoController video = VideoController(player,
    configuration: VideoControllerConfiguration(
      hwdec: PlaybackPreferences.hardwareAcceleration ? 'auto-safe' : 'no',
      enableHardwareAcceleration: PlaybackPreferences.hardwareAcceleration,
    ));
  HdrVideoController? hdrController;
  bool nativeSurface = false;
  bool textureSurface = false;
  bool nativeUnavailable = false;
  bool _changingPictureSettings = false;
  late final VideoToneMappingSession? _toneMapping = _createToneMapping();
  bool _savingStartupPicturePreset = false;
  bool _loadedStartupPicturePreset = false;
  static const _picturePresetStore = VideoPicturePresetStore();
  final _originalPictureOptions = <VideoPictureOption, String>{};
  VideoDownscaling _lastDownscalingChoice = VideoDownscaling.original;
  VideoChromaScaling _lastChromaChoice = VideoChromaScaling.original;
  VideoDithering _lastDitheringChoice = VideoDithering.original;
  bool _entryPictureShown = false;
  bool _engineStarted = false;
  bool _engineStartQueued = false;
  bool _returning = false;
  bool _exitCover = false;
  VideoPlaybackRoute<dynamic>? _playbackRoute;
  Future<void>? _fullscreenChange;
  Future<void>? _fullscreenReturn;
  int _entryAttempt = 0;
  HttpsVideoTrackWait? _trackWait;
  int? _segmentEntry, _trickplayEntry;
  TrickplayPreviewSource? _trickplay;
  List<VideoSegment> _segments = const [];
  Completer<void>? _entryReveal;
  late final _entryArtwork = ResizeImage(
    NetworkImage(
      widget.api.backdropUrl(widget.item.seriesId ?? widget.item.id).toString(),
      headers: widget.api.mediaHeaders,
    ),
    // Match the desktop detail banner so a cached decode is reusable.
    width: 1280,
    allowUpscaling: false,
  );
  bool rendererStarting = false;
  final subscriptions = <StreamSubscription<dynamic>>[];
  final _decode = VideoDecodeRecovery();
  late final _reporting = _createReporting();

  VideoPlaybackReporting _createReporting() {
    final api = widget.api;
    final base = api.baseUrl;
    final token = api.token;
    final user = api.userId;
    return VideoPlaybackReporting(
      PlaybackReporter(api),
      canSend: () => token != null && api.baseUrl == base &&
          api.token == token && api.userId == user,
      onSyncStatus: (failed) {
        if (!mounted || disposed || stopReported || _host.isClosing) return;
        final message = failed ? '播放进度暂时无法同步到 Jellyfin' : null;
        if (syncError != message) setState(() => syncError = message);
      },
    );
  }
  Timer? heartbeat;
  String? openingPlaybackError;
  bool disposed = false;
  String? error;
  bool ready = false;
  String? syncError;
  bool controlsVisible = true;
  Timer? controlsTimer;
  Timer? feedbackTimer;
  final playerFocus = FocusNode(debugLabel: 'Playback');
  final controlHolds = <String>{};
  String? controlFeedback;
  Offset? lastPointer;
  Offset? hiddenAt;
  double lastVolume = 100;
  bool get canControl => ready && !opening && !advancing && !disposed && !stopReported;
  bool get showControls => controlsVisible || !ready || error != null;
  bool opening = false;
  bool get _canRetrySoftware => _decode.canRetry(PlaybackPreferences.hardwareAcceleration);
  Future<void> _applyDecoderChoice() =>
      _setEngineProperty('hwdec', _decode.hwdec(PlaybackPreferences.hardwareAcceleration));

  bool _isHardwareDecodeError(Object error) {
    final message = error.toString().toLowerCase();
    return ['hwdec', 'hardware decoder', 'd3d11', 'dxva', 'nvdec', 'amf',
      'failed to create decoder', 'failed to initialize decoder'].any(message.contains);
  }

  Future<void> _setEngineProperty(String name, String value) async {
    try {
      await player.handle;
      final platform = player.platform;
      if (platform is NativePlayer) await platform.setProperty(name, value);
    } catch (_) {
      // Optional libmpv properties vary by bundled renderer/build.
    }
  }

  Future<void> _applySubtitleSafeArea() async {
    if (!mounted) return;
    final height = MediaQuery.sizeOf(context).height;
    final margin = showControls ? (height * .19).clamp(108.0, 190.0).round() : 48;
    await _setEngineProperty('sub-margin-y', '$margin');
  }

  Future<void> _configureVideoAudioAccess() async {
    if (!Platform.isWindows || widget.item.isAudio) return;
    _windowsAudioRequest = VideoAudioAccess.shared.label;
    if (!_videoAudioAccess.shouldRequest(windows: true, isAudio: false)) return;
    const timeout = Duration(milliseconds: 750);
    final engine = player.platform;
    try {
      if (engine is! NativePlayer) throw StateError('No native audio backend');
      await engine.setProperty('audio-exclusive', 'yes').timeout(timeout);
      final value = await engine.getProperty('audio-exclusive').timeout(timeout);
      _windowsAudioRequest = value.trim() == 'yes'
          ? '已请求独占（设备状态未验证）'
          : '独占请求未确认';
    } catch (_) {
      _windowsAudioRequest = '独占请求未确认';
    }
  }

  Future<void> _configureHdmiPassthrough() async {
    if (!Platform.isWindows || widget.item.isAudio) return;
    _hdmiAudioRequest = '关闭';
    final requested = VideoHdmiPassthrough.request(
      enabled: PlaybackPreferences.videoHdmiPassthrough,
      windows: true,
      isAudio: false,
    );
    if (requested == null) return;
    const timeout = Duration(milliseconds: 750);
    final engine = player.platform;
    try {
      if (engine is! NativePlayer) throw StateError('No native audio backend');
      await engine.setProperty('audio-spdif', requested).timeout(timeout);
      final value = await engine.getProperty('audio-spdif').timeout(timeout);
      _hdmiAudioRequest = VideoHdmiPassthrough.confirmed(value)
          ? '已启用（实际格式见播放器音频输出）'
          : '直通设置未确认';
    } catch (_) {
      _hdmiAudioRequest = '直通设置未确认';
    }
  }

  Future<void> _configurePlaybackEngine() async {
    final cache = VideoBufferProfile.request(
      sizeMiB: PlaybackPreferences.videoCacheMiB,
      windows: Platform.isWindows,
      isAudio: widget.item.isAudio,
    );
    if (cache != null) {
      await _setEngineProperty(VideoBufferProfile.property, cache);
    }
    await _applyDecoderChoice();
    await _configureVideoAudioAccess();
    await _configureHdmiPassthrough();
    // The native surface controller sets the hint per actual video transfer function.
    if (!nativeSurface) await _setEngineProperty('target-colorspace-hint', 'no');
    await _setEngineProperty('tone-mapping', VideoToneMapping.automatic.mpvValue!);
    await _setEngineProperty('audio-channels',
      PlaybackPreferences.multichannelAudio ? 'auto' : 'stereo');
    await _setEngineProperty('sub-font-provider', 'auto');
    await _setEngineProperty('sub-font', 'Microsoft YaHei UI');
    await _setEngineProperty('sub-font-size', '42');
    await _setEngineProperty('sub-border-size', '3');
    await _setEngineProperty('sub-shadow-offset', '1');
    await _setEngineProperty('sub-use-margins', 'yes');
    await _applySubtitleSafeArea();
  }

  void _scheduleHide() {
    controlsTimer?.cancel();
    if (!mounted || disposed || _returning ||
        cinemaFullscreen.transitioning || !controlsVisible ||
        !canHideControls(playing: player.state.playing, ready: canControl,
          hasError: error != null, held: controlHolds.isNotEmpty)) {
      return;
    }
    controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !disposed && !_returning &&
          !cinemaFullscreen.transitioning && canHideControls(playing: player.state.playing,
          ready: canControl, hasError: error != null, held: controlHolds.isNotEmpty)) {
        _hideControls();
      }
    });
  }

  void _hideControls() {
    controlsTimer?.cancel();
    if (!mounted || disposed || !controlsVisible || !canControl || error != null) return;
    hiddenAt = lastPointer;
    controlHolds.remove('top');
    controlHolds.remove('bottom');
    setState(() => controlsVisible = false);
    unawaited(_applySubtitleSafeArea());
  }

  void _revealControls() {
    if (disposed || !mounted) return;
    hiddenAt = null;
    if (!controlsVisible) {
      setState(() => controlsVisible = true);
      unawaited(_applySubtitleSafeArea());
    }
    _scheduleHide();
  }

  void _pointerMoved(Offset position) {
    if (cinemaFullscreen.transitioning || _returning) return;
    lastPointer = position;
    // Hiding the overlay can generate synthetic hover events at the old
    // position. Only actual pointer movement should wake it again.
    final origin = hiddenAt;
    if (!showControls && origin != null && (position - origin).distance < 8) return;
    _revealControls();
  }

  void _toggleControls() {
    if (!canControl || error != null || controlHolds.contains('panel')) return;
    if (controlsVisible) {
      _hideControls();
    } else {
      _revealControls();
    }
  }

  void _holdControls(String reason, bool held) {
    if (held) {
      controlHolds.add(reason);
      _revealControls();
    } else {
      controlHolds.remove(reason);
      _scheduleHide();
    }
  }

  Future<T?> _withPanel<T>(Future<T?> Function() open) async {
    if (!mounted || disposed || controlHolds.contains('panel')) return null;
    _holdControls('panel', true);
    try {
      return await open();
    } finally {
      if (mounted && !disposed) {
        _holdControls('panel', false);
        playerFocus.requestFocus();
        _revealControls();
      }
    }
  }

  void _showFeedback(String message) {
    if (!mounted || disposed) return;
    feedbackTimer?.cancel();
    setState(() => controlFeedback = message);
    feedbackTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted && !disposed) setState(() => controlFeedback = null);
    });
  }

  Future<void> _togglePlaying() async {
    if (!canControl) return;
    try {
      final wasPlaying = player.state.playing;
      await player.playOrPause();
      _showFeedback(wasPlaying ? '已暂停' : '继续播放');
    } catch (_) { _showFeedback('播放操作失败'); }
  }

  Future<void> _seekTo(Duration target) async {
    if (!canControl || player.state.duration <= Duration.zero) return;
    try {
      await player.seek(clampPlaybackPosition(target, player.state.duration));
    } catch (_) { _showFeedback('当前媒体无法跳转'); }
  }

  Future<void> _skip(int seconds) async {
    if (!canControl || player.state.duration <= Duration.zero) return;
    _revealControls();
    _showFeedback(seconds < 0 ? '快退 ${-seconds} 秒' : '快进 $seconds 秒');
    await _seekTo(player.state.position + Duration(seconds: seconds));
  }

  Future<void> _setVolume(double value, {bool notify = false}) async {
    if (!canControl) return;
    final target = value.clamp(0.0, 100.0).toDouble();
    if (target > 0) lastVolume = target;
    try {
      await player.setVolume(target);
      if (notify) _showFeedback(target == 0 ? '已静音' : '音量 ${target.round()}%');
    } catch (_) { _showFeedback('音量调整失败'); }
  }

  Future<void> _mute() async {
    final current = player.state.volume;
    if (current > 0) lastVolume = current;
    await _setVolume(current > 0 ? 0 : lastVolume, notify: true);
  }

  Future<void> _leaveFullscreen({bool animate = false}) async {
    try {
      await cinemaFullscreen.set(false, animate: animate);
    } catch (_) { /* A native window may already be closing. */ }
  }

  void _fullscreenChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _engineStarted && !_returning) {
        unawaited(_applySubtitleSafeArea());
      }
    });
  }

  Future<void> _backFromPlayer() async {
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    if (_returning || route?.isCurrent != true || !navigator.canPop()) return;
    final animate = !MediaQuery.disableAnimationsOf(context);
    _returning = true;
    final saved = _engineStarted ? _stopAndSave() : null;
    if (_engineStarted) {
      unawaited(player.pause().catchError((Object _) {}));
    }
    final changing = _fullscreenChange;
    if (changing != null) {
      try {
        await changing;
      } catch (_) { /* Still restore the window if a resize failed. */ }
    }
    if (!mounted || !route!.isCurrent) return;
    if (Platform.isWindows && cinemaFullscreen.value &&
        route is VideoPlaybackRoute<dynamic>) {
      // Replace the player with the actual destination in one Flutter frame.
      // No exit artwork, no route slide, and no engine teardown during resize.
      final handoff = Completer<void>();
      _fullscreenReturn = handoff.future;
      route.allowFullscreenReturn(handoff: handoff.future, saved: saved);
      nativeSurface = false;
      _host.setNativeVideoVisible(false);
      navigator.pop();
      try {
        await route.completed;
        await _paintFullscreenFrame();
        if (!_host.isClosing) await _leaveFullscreen(animate: animate);
      } finally {
        handoff.complete();
      }
      return;
    }
    // Keep an opaque Flutter frame above the native window until the detail
    // route takes over. _detachVideoHost preserves the desktop flash fix.
    final controller = hdrController;
    final coverVideo = _engineStarted && !widget.item.isAudio;
    if (coverVideo) setState(() => _exitCover = true);
    if (controller != null) {
      if (Platform.isWindows) {
        // Once Flutter is opaque, the native window behind it can detach in
        // parallel. Keep the controller so dispose waits before freeing mpv.
        await _detachVideoHost(controller, waitForDetach: false);
      } else {
        if (coverVideo) await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        await _detachVideoHost(controller);
        hdrController = null;
        if (!mounted) return;
        if (nativeSurface) setState(() => nativeSurface = false);
        _host.setNativeVideoVisible(false);
      }
    } else if (coverVideo) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    if (cinemaFullscreen.value || cinemaFullscreen.transitioning) {
      await _leaveFullscreen(animate: animate);
    }
    if (!mounted || !route.isCurrent) return;
    _playbackRoute?.allowCoveredReturn(saved: saved);
    navigator.pop();
  }

  final _toolKeys = {
    for (final tool in DesktopPlaybackTool.values) tool: GlobalKey(),
  };
  DesktopPlaybackTool? _panelTool;

  Future<void> _fromTool(DesktopPlaybackTool tool, Future<void> Function() open) async {
    if (_panelTool != null || controlHolds.contains('panel')) return;
    _panelTool = tool;
    try {
      await open();
    } finally {
      _panelTool = null;
    }
  }

  Rect? _toolAnchor(NavigatorState navigator) {
    final button = _toolKeys[_panelTool]?.currentContext?.findRenderObject();
    final viewport = navigator.context.findRenderObject();
    if (button is! RenderBox || viewport is! RenderBox ||
        !button.attached || !button.hasSize || !viewport.attached) {
      return null;
    }
    final topLeft = button.localToGlobal(Offset.zero, ancestor: viewport);
    final bottomRight = button.localToGlobal(
      button.size.bottomRight(Offset.zero), ancestor: viewport);
    if (!topLeft.isFinite || !bottomRight.isFinite) return null;
    return Rect.fromPoints(topLeft, bottomRight);
  }

  Future<T?> _sidePanel<T>(Widget child, {
    double width = 356, double maxHeight = 426, bool anchorToTool = true,
  }) {
    if (_returning) return Future<T?>.value();
    _revealControls();
    return _withPanel(() async {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final navigator = Navigator.of(context, rootNavigator: true);
      final anchor = anchorToTool ? _toolAnchor(navigator) : null;
      final route = RawDialogRoute<T>(
        barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
        barrierColor: activeItem.isAudio ? Colors.black45 : Colors.transparent,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        transitionDuration: reduceMotion
            ? Duration.zero : const Duration(milliseconds: 150),
        pageBuilder: (_, __, ___) {
          final panel = DesktopPlaybackPanel(
            width: width, maxHeight: maxHeight, anchor: anchor, child: child);
          return anchor == null ? SafeArea(child: panel) : panel;
        },
        transitionBuilder: (_, animation, __, panel) {
          if (reduceMotion) return panel;
          final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
          if (anchor != null) {
            return AnimatedBuilder(
              animation: progress,
              child: panel,
              builder: (_, child) => Transform.translate(
                offset: Offset(0, 8 * (1 - progress.value)), child: child),
            );
          }
          return AnimatedBuilder(
            animation: progress,
            child: panel,
            builder: (_, child) => Opacity(
              opacity: progress.value,
              child: Transform.translate(
                offset: Offset(12 * (1 - progress.value), 0), child: child),
            ),
          );
        },
      );
      final result = await navigator.push(route);
      // Wait for the closing panel before opening the next chooser.
      await route.completed;
      return result;
    });
  }

  Future<void> _showPlaybackInfo() async {
    if (!ready || opening || advancing) return;
    await _sidePanel<void>(PlaybackInfoPanel(player: player, api: widget.api, plan: plan,
      transcoding: false, hdrController: hdrController,
      nativeSurface: nativeSurface, windowsAudioRequest: _windowsAudioRequest,
      hdmiAudioRequest: _hdmiAudioRequest, playbackGeneration: () => _entryAttempt,
      readPerformance: Platform.isWindows ? CinemaWindow.readPlaybackMetrics : null),
      width: 428, maxHeight: 510, anchorToTool: false);
    if (mounted) _revealControls();
  }

  Future<void> _chooseEpisode() async {
    final current = activeItem;
    if (current.type != 'Episode' || current.seriesId == null || opening || advancing || !ready) return;
    final choice = await _sidePanel<JellyfinItem>(
      Builder(builder: (ctx) => buildPlaybackEpisodePanel(ctx,
        api: widget.api,
        current: current,
        load: () => widget.api.fetchSeriesEpisodes(current.seriesId!),
      )),
      width: 414, maxHeight: 470,
    );
    if (choice == null || choice.id == activeItem.id || !mounted || opening || advancing) return;
    setState(() => advancing = true);
    try { await _switchTo(choice); }
    catch (e) { if (mounted) setState(() => error = '切换剧集失败：$e'); }
    finally { if (mounted) { setState(() => advancing = false); _revealControls(); } }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _playbackRoute = route is VideoPlaybackRoute<dynamic> ? route : null;
    if (!_engineStartQueued) {
      _engineStartQueued = true;
      unawaited(_startAfterEntrance(_playbackRoute));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cinemaFullscreen.addListener(_fullscreenChanged);
  }

  Future<void> _startAfterEntrance(VideoPlaybackRoute<dynamic>? route) async {
    if (route != null && !await route.waitForEntrance()) return;
    if (!mounted || _returning || _host.isClosing) return;
    // Paint the final slide frame before initializing libmpv and its output.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _returning || _host.isClosing) return;
    setState(() => _engineStarted = true);
    // Avoid simultaneous audio from the persistent mini-player and a video.
    unawaited(_host.stopMusic());
    _host.setProgressFlusher(_stopAndSave);
    subscriptions.add(player.stream.playing.listen((_) => _revealControls()));
    subscriptions.add(player.stream.error.listen((message) {
      if (disposed || stopReported || _host.isClosing) return;
      if (opening || rendererStarting) {
        if (plan?.needsDolbyVisionDecodeRecovery == true ||
            _isHardwareDecodeError(message)) {
          openingPlaybackError = '播放内核未能启动视频解码。';
          if (_isHardwareDecodeError(message)) {
            openingPlaybackError = 'hardware decoder：视频解码器未能启动。';
          }
        } else if (RegExp(r'http|tls|tcp:|connect|could not open|failed to open|'
            r'unrecognized file format|loading failed', caseSensitive: false)
            .hasMatch(message)) {
          // Never expose URLs, server tokens or signed CDN query strings.
          openingPlaybackError = '已取得片源，但播放内核未能读取视频流。';
        }
        if (openingPlaybackError != null) _trackWait?.cancel();
        return;
      }
      if (_canRetrySoftware &&
          (plan?.needsDolbyVisionDecodeRecovery == true ||
            _isHardwareDecodeError(message))) {
        _recoverPlayback(() => _retryWithSoftware(_reportPosition()));
      } else if (mounted) {
        setState(() => error = '原画播放失败：$message');
      }
    }));
    subscriptions.add(player.stream.completed.listen((completed) {
      if (completed && !opening && !disposed && !advancing) {
        unawaited(_advance(completed: true));
      }
    }));
    _start();
  }

  void _recoverPlayback(Future<void> Function() repair) {
    unawaited(_session.recover(() async {
      if (disposed || stopReported || _host.isClosing) return;
      await repair();
    }).catchError((Object failure) {
      if (mounted && !stopReported) setState(() => error = '$failure');
    }));
  }

  Future<bool> _prepareOutput() async {
    if (activeItem.isAudio) return true;
    if (nativeSurface) return true;
    if (textureSurface || nativeUnavailable) return false;
    final eligibility = await hdrSurfaceEligibility();
    if (disposed || stopReported || _host.isClosing) return false;
    if (!eligibility.eligible) {
      nativeUnavailable = true;
      if (mounted) setState(() => textureSurface = true);
      return false;
    }
    final route = _playbackRoute;
    if (route != null && !await route.waitForEntrance()) return false;
    if (!mounted || disposed || stopReported || _host.isClosing) return false;
    final controller = HdrVideoController(player);
    hdrController = controller;
    bool canReveal() => mounted && !disposed && !stopReported && !_host.isClosing;
    void reveal() {
      setState(() => nativeSurface = true);
      _host.setNativeVideoVisible(true);
    }
    final bool attached;
    if (Platform.isWindows) {
      attached = await attachWindowsVideoHost(
        attach: () async => await controller.attach() == HdrAttachResult.attached,
        canReveal: canReveal,
        reveal: reveal,
      );
    } else {
      // A platform view (or the Linux video box) must lay out before attach.
      reveal();
      await WidgetsBinding.instance.endOfFrame;
      if (!canReveal()) return false;
      attached = await controller.attach() == HdrAttachResult.attached;
    }
    if (!canReveal()) return false;
    if (attached) return true;
    await _useTexture();
    return false;
  }

  Future<void> _detachVideoHost(HdrVideoController controller,
      {bool waitForDetach = true}) async {
    if (Platform.isWindows && mounted && (nativeSurface || !waitForDetach)) {
      await detachWindowsVideoHost(
        cover: () {
          if (nativeSurface) setState(() => nativeSurface = false);
          _host.setNativeVideoVisible(false);
        },
        afterFrame: () => WidgetsBinding.instance.endOfFrame,
        detach: controller.detach,
        waitForDetach: waitForDetach,
      );
    } else {
      await controller.detach();
    }
  }

  Future<void> _useTexture() async {
    nativeUnavailable = true;
    await _toneMapping?.reset();
    final baseline = Map.of(_originalPictureOptions);
    _originalPictureOptions.clear();
    _lastDownscalingChoice = VideoDownscaling.original;
    _lastChromaChoice = VideoChromaScaling.original;
    _lastDitheringChoice = VideoDithering.original;
    for (final setting in baseline.entries) {
      await _setEngineProperty(setting.key.property, setting.value);
    }
    final controller = hdrController;
    if (controller != null) await _detachVideoHost(controller);
    hdrController = null;
    if (disposed || stopReported || _host.isClosing) return;
    setState(() { nativeSurface = false; textureSurface = true; });
    _host.setNativeVideoVisible(false);
    // Let the fallback Video initialize before opening its stream.
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _retryWithSoftware(Duration position) async {
    if (disposed || stopReported || _host.isClosing ||
        !_decode.trySoftware(PlaybackPreferences.hardwareAcceleration)) {
      return;
    }
    await _openPlan(resumeOverride: position);
  }

  Future<bool> _waitForDecodedVideoParams() async {
    final native = player.platform;
    if (native is! NativePlayer) return false;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (disposed || stopReported || _host.isClosing || openingPlaybackError != null) return false;
      try {
        final values = await Future.wait([
          native.getProperty('video-params/w').timeout(const Duration(milliseconds: 500)),
          native.getProperty('video-params/h').timeout(const Duration(milliseconds: 500)),
        ]);
        final width = double.tryParse(values[0]) ?? 0;
        final height = double.tryParse(values[1]) ?? 0;
        if (width > 0 && height > 0) return true;
      } catch (_) { /* mpv may not publish video parameters until its first decoded frame. */ }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  static const _dolbyOriginalError =
      '当前设备无法以原画渲染这个杜比视界版本。';

  Future<void> _start() async {
    if (opening || disposed || stopReported || _host.isClosing) return;
    try {
      await _session.start(configure: _configurePlaybackEngine, open: _openPlan);
    } catch (e) {
      if (mounted && !stopReported) setState(() => error = '$e');
    }
  }

  Future<void> _advance({bool backwards = false, bool completed = false}) async {
    if (advancing || disposed || opening || stopReported) return;
    advancing = true;
    try {
      final current = activeItem;
      await _selectItem(() async {
        if (current.isAudio) {
          final next = backwards ? musicQueue.previous() : musicQueue.next(completed: completed);
          return next == null ? null : playQueue[next];
        }
        if (!backwards && current.type == 'Episode') {
          return widget.api.fetchNextEpisode(current);
        }
        return null;
      }, restart: completed && current.isAudio && musicQueue.repeat == RepeatMode.one);
    } catch (e) {
      if (mounted && !stopReported) setState(() => error = '切换下一项失败：$e');
    } finally {
      advancing = false;
    }
  }

  bool _currentEntry(int attempt) => mounted && !_returning && !disposed &&
      !stopReported && !_host.isClosing && attempt == _entryAttempt;

  Future<void> _waitForHttpsVideoTracks(int attempt) async {
    // AVI/MXF indexes and MP4 metadata at the end can require many HTTPS range
    // requests before libmpv publishes any tracks. Keep the entry cover up.
    if (!_currentEntry(attempt) || openingPlaybackError != null) return;
    final wait = _trackWait = HttpsVideoTrackWait();
    _host.closing.addListener(wait.cancel);
    try {
      await wait.wait(player.state.tracks, player.stream.tracks);
    } finally {
      _host.closing.removeListener(wait.cancel);
      if (identical(_trackWait, wait)) _trackWait = null;
    }
  }

  Future<bool> _shouldRetryMissingHevcFrame(int attempt) async {
    final engine = player.platform;
    final isWindows = Platform.isWindows;
    final canRetry = _canRetrySoftware;
    final codec = plan?.videoTrack?.codec;
    if (!canProbeMissingHevcFrame(
          isWindows: isWindows, canRetrySoftware: canRetry, codec: codec) ||
        engine is! NativePlayer || !_currentEntry(attempt)) {
      return false;
    }
    try {
      // libmpv can finish a hardware open without a decoder error or a frame.
      // A renderer notification timeout alone is not a failed decode.
      final idle = await engine.getProperty('idle-active');
      final eof = await engine.getProperty('eof-reached');
      final width = await engine.getProperty('video-out-params/w');
      return shouldRetryMissingHevcFrame(
        isWindows: isWindows,
        canRetrySoftware: canRetry,
        codec: codec,
        idleActive: idle == 'yes',
        eofReached: eof == 'yes',
        videoWidth: width,
        openingError: openingPlaybackError,
        isCurrentEntry: _currentEntry(attempt),
      );
    } catch (_) {
      return false;
    }
  }

  void _onEntryRevealed() {
    final reveal = _entryReveal;
    if (reveal != null && !reveal.isCompleted) reveal.complete();
  }

  Future<void> _revealEntryPicture(int attempt, {required bool native}) async {
    bool current() => _currentEntry(attempt) && !_entryPictureShown;
    if (!current()) return;

    var firstFrame = false;
    try {
      if (native) {
        final engine = player.platform;
        if (engine is NativePlayer) {
          firstFrame = await waitForNativeVideoPicture(
            readPasses: () => engine.getProperty('vo-passes'),
            isCurrent: current,
          );
        }
      } else {
        await video.waitUntilFirstFrameRendered
            .timeout(const Duration(seconds: 3));
        firstFrame = true;
      }
    } catch (_) {
      // Don't leave a permanent curtain if the renderer never publishes its
      // notification. The existing playback error/retry remains available.
    }
    if (!current()) return;
    if (!firstFrame && await _shouldRetryMissingHevcFrame(attempt)) {
      throw const _NoDecodedVideoFrame();
    }
    if (!current()) return;
    if (!native && !firstFrame &&
        !player.state.tracks.video.any((track) => isRealTrack(track.id)) &&
        player.state.duration == Duration.zero) {
      throw const JellyfinApiException('已请求片源，但未读到视频轨或时长。');
    }
    // Keep the cover for the frame scheduling the texture/host update.
    WidgetsBinding.instance.ensureVisualUpdate();
    await WidgetsBinding.instance.endOfFrame;
    if (!current()) return;
    if (openingPlaybackError != null) throw StateError(openingPlaybackError!);

    final reveal = Completer<void>();
    _entryReveal = reveal;
    setState(() => _entryPictureShown = true);
    try {
      // Normally onEnd follows the wipe. Also allow reduced-motion / hidden
      // windows to proceed when Flutter next paints a frame.
      await reveal.future.timeout(const Duration(milliseconds: 450),
        onTimeout: () {});
      if (!_currentEntry(attempt)) return;
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      if (identical(_entryReveal, reveal)) _entryReveal = null;
    }
  }

  Future<void> _openPlan({Duration? resumeOverride}) async {
    if (disposed || _host.isClosing) return;
    final attempt = _session.beginOpen(
      forceTranscode: false, resumeOverride: resumeOverride);
    if (attempt == null) return;
    _trackWait?.cancel();
    final entryAttempt = ++_entryAttempt;
    final selection = attempt.plan;
    final target = attempt.target;
    final windowsVideo = Platform.isWindows && !activeItem.isAudio;
    final httpsVideo = windowsVideo && target.scheme == 'https';
    final seekTo = attempt.resume;
    final engineStart = attempt.engineStart;
    // Prime the first frame without playing audio or skipping the opening
    // dialogue behind the artwork. Subsequent opens do not use this curtain.
    final holdForEntry = !activeItem.isAudio && !_entryPictureShown;
    opening = true;
    openingPlaybackError = null;
    if (mounted) setState(() { ready = false; error = null; });
    try {
      await _toneMapping?.reset();
      if (!_currentEntry(entryAttempt)) return;
      rendererStarting = true;
      final native = await _prepareOutput();
      if (disposed || stopReported || _host.isClosing) return;
      if (!native && selection.isDolbyVision) {
        throw StateError(_dolbyOriginalError);
      }
      // Native/texture output initialization may change the decoder option.
      await _applyDecoderChoice();
      if (windowsVideo) {
        await _setEngineProperty('network-timeout', httpsVideo ? '25' : '5');
        await _setEngineProperty('cache-on-disk', httpsVideo ? 'no' : 'yes');
      }
      if (!_currentEntry(entryAttempt)) return;
      // Let mpv apply its start position during opening, not an early seek
      // that can be discarded while the media is still loading.
      await player.open(Media(target.toString(), httpHeaders: widget.api.mediaHeaders,
        start: engineStart > Duration.zero ? engineStart : null),
        play: !holdForEntry)
          .timeout(const Duration(seconds: 12), onTimeout: () {
        throw const JellyfinApiException('已取得片源，但播放内核打开视频流超时。');
      });
      if (disposed || stopReported || _host.isClosing) return;
      if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
      if (httpsVideo && shouldWaitForVideoTracks(selection)) {
        await _waitForHttpsVideoTracks(entryAttempt);
        if (!_currentEntry(entryAttempt)) return;
        if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
      }
      if (nativeSurface && hdrController != null && !activeItem.isAudio) {
        // Wait until the demuxer has exposed a video track before probing the VO.
        if (!httpsVideo && !player.state.tracks.video.any((track) => isRealTrack(track.id))) {
          try { await player.stream.tracks.firstWhere((tracks) => tracks.video.any((track) => isRealTrack(track.id)))
            .timeout(const Duration(seconds: 8)); } on TimeoutException { /* Probe the actual output below. */ }
        }
        if (disposed || stopReported || _host.isClosing) return;
        final output = await hdrController!.awaitVideoOutput();
        if (disposed || stopReported || _host.isClosing) return;
        if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
        if (output != HdrOutputStart.started) {
          if (await _shouldRetryMissingHevcFrame(entryAttempt)) {
            throw const _NoDecodedVideoFrame();
          }
          if (!_currentEntry(entryAttempt)) return;
          // Keep the native surface for the local P7 soft-decode attempt.
          if (selection.isDolbyVisionProfile7 && _canRetrySoftware) {
            throw StateError('杜比视界 P7 原画未启动视频输出');
          }
          if (selection.isDolbyVision) throw StateError(_dolbyOriginalError);
          await player.pause();
          await _useTexture();
          if (disposed || stopReported || _host.isClosing) return;
          await _openPlan(resumeOverride: seekTo);
          return;
        }
      }
      rendererStarting = false;
      if (selection.needsDolbyVisionDecodeRecovery) {
        final decoded = await _waitForDecodedVideoParams();
        if (!decoded) {
          throw StateError('${selection.videoTrack!.hdrLabel} 未输出有效视频帧');
        }
      }
      if (engineStart > Duration.zero && player.state.position < engineStart - const Duration(seconds: 2)) {
        try {
          await player.stream.duration.firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 3));
        } on TimeoutException { /* Some streams do not publish a duration. */ }
        if (disposed || stopReported) return;
        if (player.state.position < engineStart - const Duration(seconds: 2)) {
          await player.seek(engineStart);
        }
      }
      if (disposed || stopReported || _host.isClosing) return;
      if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
      if (holdForEntry) {
        await _applyStartupPicturePreset(entryAttempt);
        if (!_currentEntry(entryAttempt)) return;
        if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
        await _revealEntryPicture(entryAttempt, native: nativeSurface);
        if (!_currentEntry(entryAttempt)) return;
        if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
        await player.play();
        if (!_currentEntry(entryAttempt)) return;
      } else if (await _shouldRetryMissingHevcFrame(entryAttempt)) {
        throw const _NoDecodedVideoFrame();
      }
      if (!_currentEntry(entryAttempt)) return;
      _session.markOpened();
      final position = seekTo > Duration.zero ? seekTo : _reportPosition();
      opening = false;
      if (mounted) {
        setState(() => ready = true);
        _revealControls();
      }
      _reporting.begin(selection, position: position,
        paused: !player.state.playing, playMethod: selection.playMethod);
      heartbeat ??= PlaybackReporter.heartbeat(_reportProgress);
      unawaited(_readSegments(entryAttempt));
      unawaited(_readTrickplay(entryAttempt, selection));
      if (player.state.completed && !advancing) {
        unawaited(_advance(completed: true));
      }
    } catch (e) {
      rendererStarting = false;
      opening = false;
      if (disposed || stopReported || _host.isClosing) return;
      final message = e.toString();
      final dolbyOutputUnavailable = message.contains(_dolbyOriginalError);
      if (_canRetrySoftware && (e is _NoDecodedVideoFrame ||
          _isHardwareDecodeError(e) ||
          (selection.needsDolbyVisionDecodeRecovery && !dolbyOutputUnavailable))) {
        await _retryWithSoftware(seekTo);
      } else if (mounted) {
        setState(() => error = dolbyOutputUnavailable
            ? _dolbyOriginalError : '原画播放失败：$message');
      }
    }
  }

  Future<void> _reportProgress() async {
    if (opening || stopReported || _host.isClosing) return;
    _reporting.progress(position: _reportPosition(), paused: !player.state.playing);
  }

  Duration _reportPosition() => _session.position();

  Future<void> _stopAndSave() => _session.close(() async {
    _trackWait?.cancel();
    if (_host.isClosing) unawaited(player.pause().catchError((Object _) {}));
    heartbeat?.cancel();
    heartbeat = null;
    final selection = plan;
    if (selection != null) {
      await _reporting.end(selection, position: _reportPosition(), saveOnExit: true)
          .timeout(const Duration(seconds: 3), onTimeout: () {});
    }
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_engineStarted) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      unawaited(_reportProgress());
    } else if (state == AppLifecycleState.resumed) {
      _revealControls();
    }
  }

  @override
  void dispose() {
    disposed = true;
    if (_engineStarted) _toneMapping?.stopWatching();
    WidgetsBinding.instance.removeObserver(this);
    cinemaFullscreen.removeListener(_fullscreenChanged);
    if (_fullscreenReturn == null && !_host.isClosing &&
        (cinemaFullscreen.value || cinemaFullscreen.transitioning)) {
      unawaited(_leaveFullscreen());
    }
    controlsTimer?.cancel();
    feedbackTimer?.cancel();
    playerFocus.dispose();
    heartbeat?.cancel();
    if (_engineStarted) {
      unawaited(_stopAndSave().whenComplete(
          () => _host.clearProgressFlusher(_stopAndSave)));
    }
    for (final subscription in subscriptions) { subscription.cancel(); }
    final controller = hdrController;
    if (nativeSurface) WidgetsBinding.instance.addPostFrameCallback((_) => _host.setNativeVideoVisible(false));
    if (_engineStarted) {
      unawaited(() async {
        // Paint the revealed route once before releasing engine resources.
        final fullscreenReturn = _fullscreenReturn;
        if (fullscreenReturn != null) {
          await fullscreenReturn;
        } else if (!_host.isClosing && _returning) {
          await WidgetsBinding.instance.endOfFrame;
        }
        if (controller != null) await controller.detach();
        await player.dispose();
      }());
    }
    super.dispose();
  }

  Future<void> _showQueue() async {
    final selected = await _sidePanel<int>(Builder(builder: (ctx) =>
      buildPlaybackQueuePanel(ctx, items: playQueue, currentIndex: queueIndex)));
    if (selected == null || selected == queueIndex || !mounted) return;
    musicQueue.select(selected);
    // A direct track selection should use the same session-stop/start flow.
    await _switchTo(playQueue[selected]);
  }

  Future<void> _stopPrevious(PlaybackPlan previous, Duration position) async {
    unawaited(_reporting.end(previous, position: position));
  }

  Future<void> _selectItem(Future<JellyfinItem?> Function() resolve, {
    bool restart = false,
  }) => _session.switchItem(resolve, restart: restart,
    prepareEngine: () async {},
    stopPrevious: _stopPrevious,
    didSelect: _resetPlaybackRecovery,
    open: _openPlan,
  );

  void _resetPlaybackRecovery() {
    openingPlaybackError = null;
    _decode.reset();
    if (mounted) setState(() { error = null; syncError = null; ready = false; });
  }

  Future<void> _switchTo(JellyfinItem target, {bool restart = false}) =>
    _selectItem(() async => target, restart: restart);

  Future<void> _chooseSource() async {
    if (sources.length <= 1) return;
    final choice = await _sidePanel<PlaybackPlan>(Builder(builder: (ctx) =>
      buildPlaybackSourcePanel(ctx,
        sources: sources, selectedSourceId: plan?.mediaSourceId)));
    if (choice == null || !mounted || choice.mediaSourceId == plan?.mediaSourceId) return;
    await _session.switchSource(choice,
      stopPrevious: _stopPrevious,
      didSelect: _resetPlaybackRecovery,
      open: _openPlan);
  }

  Future<void> _chooseAudioTrack() async {
    final available = player.state.tracks.audio.where((t) => isRealTrack(t.id)).toList();
    final selectedId = player.state.track.audio.id;
    await _sidePanel<void>(Builder(builder: (ctx) => buildPlaybackAudioPanel(ctx,
      available: available,
      selectedId: selectedId,
      metadataPlan: plan,
      onSelect: player.setAudioTrack,
    )));
  }

  Future<void> _chooseSubtitleTrack() async {
    final available = player.state.tracks.subtitle.where((t) => isRealTrack(t.id)).toList();
    final selectedId = player.state.track.subtitle.id;
    await _sidePanel<void>(Builder(builder: (ctx) => buildPlaybackSubtitlePanel(ctx,
      available: available,
      selectedId: selectedId,
      metadataPlan: plan,
      externalSubtitles: plan?.externalSubtitles ?? const [],
      onSelect: _setMainSubtitle,
      onExternal: _loadExternalSubtitle,
    )));
  }

  bool get _hasSecondarySubtitlePath => canControl && nativeSurface &&
      !activeItem.isAudio && player.platform is NativePlayer;

  Future<void> _setMainSubtitle(SubtitleTrack track) async {
    final entry = _entryAttempt;
    final engine = player.platform;
    if (_hasSecondarySubtitlePath && engine is NativePlayer) {
      // Changing the primary can make it identical to the secondary.
      // Keep the existing primary selector authoritative.
      await _setEngineProperty(VideoSecondarySubtitle.localProperty, 'no');
    }
    if (_currentEntry(entry) && canControl) await player.setSubtitleTrack(track);
  }

  Future<void> _showSecondarySubtitle(int entry) async {
    final engine = player.platform;
    bool current() => _currentEntry(entry) && _hasSecondarySubtitlePath;
    if (engine is! NativePlayer || !current()) return;
    const timeout = Duration(milliseconds: 600);
    Future<String> read(String key) =>
        engine.getProperty(key, waitForInitialization: false).timeout(timeout);
    try {
      final main = (await read('sid')).trim();
      final selected = (await read(VideoSecondarySubtitle.property)).trim();
      if (!current()) return;
      if ((int.tryParse(main) ?? 0) <= 0 && selected == 'no') {
        _showFeedback('请先选一条主字幕');
        return;
      }
      final allowed = player.state.tracks.subtitle
          .where((track) => VideoSecondarySubtitle.supported(track, main)).toList();
      final choice = await _sidePanel<String>(Builder(builder: (ctx) =>
        buildSecondarySubtitlePanel(ctx, tracks: allowed, selectedId: selected)));
      if (choice == null || !current()) return;
      if (choice != 'no' && !player.state.tracks.subtitle.any(
          (track) => track.id == choice && VideoSecondarySubtitle.supported(track, main))) {
        return;
      }
      final verified = await VideoSecondarySubtitle.apply(choice,
          current: current, read: read,
          write: (key, value) => engine.setProperty(
              key, value, waitForInitialization: false).timeout(timeout));
      if (current()) {
        _showFeedback(verified
            ? (choice == 'no' ? '已关闭第二字幕' : '已启用第二字幕')
            : '未确认第二字幕已应用');
      }
    } catch (_) {
      if (current()) _showFeedback('无法读取或设置第二字幕');
    }
  }

  Future<void> _loadExternalSubtitle(ExternalSubtitle subtitle) async {
    final entry = _entryAttempt;
    try {
      final content = await widget.api.downloadSubtitle(subtitle);
      if (!_currentEntry(entry) || !canControl) return;
      await _setMainSubtitle(SubtitleTrack.data(content, title: subtitle.label));
    } catch (e) {
      if (mounted) setState(() => error = '字幕加载失败：$e');
    }
  }

  Future<void> _chooseAudioOutput() async {
    final engine = player.platform;
    if (engine is! NativePlayer || !canControl) return;
    final attempt = _entryAttempt;
    bool current() => _currentEntry(attempt) && canControl;
    final selected = player.state.audioDevice.name;
    final device = await _sidePanel<AudioDevice>(Builder(builder: (ctx) =>
        StreamBuilder<List<AudioDevice>>(
          initialData: player.state.audioDevices,
          stream: player.stream.audioDevices,
          builder: (ctx, snapshot) => buildPlaybackOutputPanel(
            ctx, devices: snapshot.data ?? const [], selected: selected,
          ),
        )));
    if (device == null || !current() || device.name == selected) return;
    if (device.name != 'auto' &&
        !player.state.audioDevices.any((candidate) => candidate.name == device.name)) {
      _showFeedback('这个设备已断开，未切换输出');
      return;
    }
    try {
      const timeout = Duration(milliseconds: 900);
      await player.setAudioDevice(device).timeout(timeout);
      final requested = await engine.getProperty('audio-device').timeout(timeout);
      if (!current()) return;
      if (requested.trim() == device.name) {
        _showFeedback('已指定：${videoAudioDeviceLabel(device)}');
      } else {
        _showFeedback('未能确认设备设置，请试试系统默认设备');
      }
    } catch (_) {
      if (current()) _showFeedback('未能确认设备设置，请试试系统默认设备');
    }
  }

  Future<void> _recoverDefaultPcm() async {
    if (_recoveringPcm || !Platform.isWindows || activeItem.isAudio || !canControl) return;
    final engine = player.platform;
    if (engine is! NativePlayer) return;
    final entry = _entryAttempt;
    bool current() => _currentEntry(entry) && canControl;
    _recoveringPcm = true;
    try {
      const timeout = Duration(milliseconds: 600);
      Future<String> read(String key) => engine.getProperty(key).timeout(timeout);
      final previous = (await read('aid')).trim();
      if (!current()) return;
      if (!player.state.tracks.audio.any((track) => isRealTrack(track.id))) {
        _showFeedback('当前视频没有可恢复的音轨');
        return;
      }
      final selected = player.state.track.audio.id;
      final trackId = int.tryParse(selected) != null ? selected
          : int.tryParse(previous) != null ? previous : 'auto';
      final requested = await requestDefaultVideoPcm(
        trackId: trackId,
        isCurrent: current,
        write: (name, value) => engine.setProperty(name, value).timeout(timeout),
      );
      if (!requested) return;
      _windowsAudioRequest = '已请求共享（当前播放）';
      _hdmiAudioRequest = '已请求关闭（当前播放）';
      for (var attempt = 0; attempt < 5; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!current()) return;
        final values = await Future.wait([
          read('audio-out-params/format'), read('current-ao'),
          read('audio-device'), read('audio-exclusive'), read('audio-spdif'),
        ]);
        if (!current()) return;
        final probe = PlaybackProbe({
          'audio-out-params/format': values[0], 'current-ao': values[1],
        });
        if (probe.audioOutputMode == 'PCM' && probe.read('current-ao') != null &&
            values[2].trim() == 'auto' && values[3].trim() == 'no' &&
            values[4].trim().isEmpty) {
          _showFeedback('已恢复 PCM，使用系统默认设备');
          return;
        }
      }
      if (current()) _showFeedback('已请求默认 PCM，输出未确认');
    } catch (_) {
      if (current()) _showFeedback('未能确认 PCM 恢复，请退出视频后重试');
    } finally {
      _recoveringPcm = false;
    }
  }

  Future<void> _applyEngineSetting(String value) async {
    switch (value) {
      case 'hw:on':
        PlaybackPreferences.hardwareAcceleration = true;
        _decode.reset();
        await _applyDecoderChoice();
        break;
      case 'hw:off':
        PlaybackPreferences.hardwareAcceleration = false;
        _decode.reset();
        await _applyDecoderChoice();
        break;
      case 'audio:auto':
        PlaybackPreferences.multichannelAudio = true;
        await _setEngineProperty('audio-channels', 'auto');
        break;
      case 'audio:stereo':
        PlaybackPreferences.multichannelAudio = false;
        await _setEngineProperty('audio-channels', 'stereo');
        break;
    }
    if (mounted) setState(() {});
  }

  Future<void> _copyAudioDiagnostic(int attempt) async {
    final engine = player.platform;
    if (engine is! NativePlayer || !_currentEntry(attempt) || !canControl) {
      return;
    }
    final negotiated = plan?.videoDelivery(serverPath: false);
    final readings = await Future.wait(
        VideoAudioDiagnostic.properties.map((key) async {
      try {
        return MapEntry(key, await engine.getProperty(key)
            .timeout(const Duration(milliseconds: 600)));
      } catch (_) {
        return null;
      }
    }));
    if (!_currentEntry(attempt) || !canControl) return;
    final probe = PlaybackProbe(
        Map.fromEntries(readings.whereType<MapEntry<String, String>>()));
    try {
      await Clipboard.setData(ClipboardData(
          text: VideoAudioDiagnostic.format(probe, negotiated: negotiated)));
      if (_currentEntry(attempt)) _showFeedback('已复制音频诊断');
    } catch (_) {
      if (_currentEntry(attempt)) _showFeedback('无法复制音频诊断');
    }
  }

  Future<void> _showAudioTiming(int attempt) async {
    final engine = player.platform;
    bool current() => _currentEntry(attempt) && canControl && !activeItem.isAudio;
    if (engine is! NativePlayer || !current()) return;
    const timeout = Duration(milliseconds: 600);
    Future<String> read(String key) =>
        engine.getProperty(key, waitForInitialization: false).timeout(timeout);
    try {
      final ms = VideoAudioTiming.milliseconds(await read('audio-delay'));
      if (!current()) return;
      if (ms == null) {
        _showFeedback('无法读取当前音画校准');
        return;
      }
      final selected = await _sidePanel<int>(Builder(
          builder: (ctx) => buildPlaybackAudioTimingPanel(ctx, ms)));
      if (selected == null || !current()) return;
      final applied = await VideoAudioTiming.apply(
        selected,
        isCurrent: current,
        write: (key, value) => engine
            .setProperty(key, value, waitForInitialization: false)
            .timeout(timeout),
        read: read,
      );
      if (current()) {
        _showFeedback(applied
            ? VideoAudioTiming.adjustment(selected)
            : '未确认音画校准已应用');
      }
    } catch (_) {
      if (current()) _showFeedback('未能确认音画校准');
    }
  }

  Future<void> _readTrickplay(int entry, PlaybackPlan selected) async {
    if (!_currentEntry(entry) || selected.item.isAudio) {
      return;
    }
    final preview = await widget.api.fetchTrickplay(
        selected.item.id, selected.mediaSourceId);
    if (preview == null || !_currentEntry(entry)) return;
    setState(() {
      _trickplayEntry = entry;
      _trickplay = preview;
    });
  }

  bool get _canReadSegments => canControl && !activeItem.isAudio &&
      sources.length == 1 && VideoSegment.sameItem(activeItem.id, plan?.mediaSourceId);

  Future<void> _readSegments(int entry) async {
    if (!_currentEntry(entry) || !_canReadSegments) return;
    final segments = await widget.api.fetchVideoSegments(activeItem.id);
    if (segments.isEmpty || !_currentEntry(entry) || !_canReadSegments) return;
    setState(() {
      _segmentEntry = entry;
      _segments = segments;
    });
  }

  Widget _segmentButton(int entry) => StreamBuilder<Duration>(
      stream: player.stream.position, initialData: player.state.position,
      builder: (context, position) {
        final segment = VideoSegment.at(_segments,
            position.data ?? Duration.zero, player.state.duration);
        if (segment == null) return const SizedBox.shrink();
        final palette = CinemaAppearanceScope.of(context).palette;
        return FilledButton.tonalIcon(
          style: FilledButton.styleFrom(
            foregroundColor: palette.foreground,
            backgroundColor: MediaQuery.highContrastOf(context)
                ? palette.surface
                : palette.surface.withValues(alpha: palette.isDark ? .73 : .77),
          ),
          icon: const Icon(Icons.skip_next_rounded),
          label: Text(segment.label),
          onPressed: () {
            if (!_currentEntry(entry) || !_canReadSegments ||
                controlHolds.contains('panel') ||
                !identical(segment, VideoSegment.at(_segments,
                    player.state.position, player.state.duration))) {
              return;
            }
            unawaited(_seekTo(segment.end));
          },
        );
      });

  bool get _canReadChapters => canControl && !activeItem.isAudio &&
      player.state.duration > Duration.zero && player.platform is NativePlayer;

  Future<void> _showChapters() async {
    final engine = player.platform;
    if (!_canReadChapters || engine is! NativePlayer) return;
    final attempt = _entryAttempt;
    bool current() => _currentEntry(attempt) && _canReadChapters;
    final chapters = VideoChapter.read(engine.getProperty,
        duration: player.state.duration, isCurrent: current);
    final position = player.state.position;
    final target = await _sidePanel<Duration>(Builder(builder: (ctx) =>
      buildPlaybackChapterPanel(ctx, chapters: chapters, position: position,
        format: _format)));
    if (target != null && current()) await _seekTo(target);
  }

  Future<void> _showSettings() async {
    if (!canControl) return;
    final settingsAttempt = _entryAttempt;
    final windowsVideoAudio = Platform.isWindows &&
        !activeItem.isAudio && player.platform is NativePlayer;
    final choice = await _sidePanel<String>(Builder(builder: (ctx) =>
      buildPlaybackSettingsPanel(ctx,
        hasMultipleSources: sources.length > 1,
        showPictureSettings: !activeItem.isAudio,
        showPcmRecovery: windowsVideoAudio,
        showAudioDiagnostic: windowsVideoAudio,
        showAudioTiming: windowsVideoAudio,
        showChapters: _canReadChapters,
        showSecondarySubtitle: _hasSecondarySubtitlePath,
      )));
    if (choice == null || !_currentEntry(settingsAttempt) || !canControl) return;
    if (choice == 'pcm-recovery') {
      await _recoverDefaultPcm();
    } else if (choice == 'audio-diagnostic') {
      await _copyAudioDiagnostic(settingsAttempt);
    } else if (choice == 'audio-timing') {
      await _showAudioTiming(settingsAttempt);
    } else if (choice == 'secondary-subtitle') {
      await _showSecondarySubtitle(settingsAttempt);
    } else if (choice == 'chapters') {
      await _showChapters();
    } else if (choice == 'picture-center') {
      await _showPictureCenter();
    } else if (choice == 'source') {
      await _chooseSource();
    }
  }

  Future<void> _showSpeed() async {
    if (!canControl) return;
    final attempt = _entryAttempt;
    final rate = await _sidePanel<double>(Builder(builder: (ctx) =>
      buildPlaybackSpeedPanel(ctx, player.state.rate)), width: 292);
    if (rate == null || !_currentEntry(attempt) || !canControl) return;
    await player.setRate(rate);
    _showFeedback('播放速度 $rate×');
  }

  Future<void> _showOutput() async {
    if (!canControl) return;
    final attempt = _entryAttempt;
    bool current() => _currentEntry(attempt) && canControl;
    final choice = await _sidePanel<PlaybackOutputChoice>(
      Builder(builder: buildPlaybackOutputMenu), width: 292);
    if (choice == null || !current()) return;
    switch (choice) {
      case PlaybackOutputChoice.decoder:
        final hardware = await _sidePanel<bool>(Builder(builder: (ctx) =>
          buildPlaybackDecoderPanel(ctx, PlaybackPreferences.hardwareAcceleration)),
          width: 292);
        if (hardware != null && current()) {
          await _applyEngineSetting(hardware ? 'hw:on' : 'hw:off');
        }
      case PlaybackOutputChoice.channels:
        final automatic = await _sidePanel<bool>(Builder(builder: (ctx) =>
          buildPlaybackChannelPanel(ctx, PlaybackPreferences.multichannelAudio)),
          width: 292);
        if (automatic != null && current()) {
          await _applyEngineSetting(automatic ? 'audio:auto' : 'audio:stereo');
        }
      case PlaybackOutputChoice.device:
        await _chooseAudioOutput();
    }
  }

  String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_backFromPlayer());
    },
    child: _engineStarted ? _buildPlayer() : _buildEntrance(),
  );

  Widget _buildEntrance() => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): _backFromPlayer,
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          if (!widget.item.isAudio)
            VideoPlaybackArtwork(visible: true, image: _entryArtwork),
          Positioned(top: 0, left: 0, right: 0,
            child: CinemaThemed(child: VideoPlaybackHeader(
              title: widget.item.name,
              subtitle: widget.item.subtitle,
              isAudio: widget.item.isAudio,
              playMethod: null,
              usingTranscode: false,
              canControl: false,
              onBack: _backFromPlayer,
              onInfo: () {},
            ))),
        ]),
      ),
    ),
  );

  Widget _buildPlayer() => CallbackShortcuts(bindings: {
    const SingleActivator(LogicalKeyboardKey.space): () => unawaited(_togglePlaying()),
    const SingleActivator(LogicalKeyboardKey.arrowLeft): () => unawaited(_skip(-10)),
    const SingleActivator(LogicalKeyboardKey.arrowRight): () => unawaited(_skip(10)),
    const SingleActivator(LogicalKeyboardKey.arrowUp): () => unawaited(_setVolume(player.state.volume + 5, notify: true)),
    const SingleActivator(LogicalKeyboardKey.arrowDown): () => unawaited(_setVolume(player.state.volume - 5, notify: true)),
    const SingleActivator(LogicalKeyboardKey.keyM): () => unawaited(_mute()),
    const SingleActivator(LogicalKeyboardKey.f11): () => unawaited(_toggleFullscreen()),
    const SingleActivator(LogicalKeyboardKey.keyF): () => unawaited(_toggleFullscreen()),
    const SingleActivator(LogicalKeyboardKey.keyI): () => unawaited(_showPlaybackInfo()),
    const SingleActivator(LogicalKeyboardKey.keyE): () => unawaited(_chooseEpisode()),
    const SingleActivator(LogicalKeyboardKey.escape): () async {
      if (!activeItem.isAudio && !_entryPictureShown) {
        await _backFromPlayer();
      } else if (cinemaFullscreen.value) {
        await _changeFullscreen(false);
      } else {
        _hideControls();
      }
    },
  }, child: Focus(focusNode: playerFocus, autofocus: true, child: Scaffold(
    backgroundColor: nativeSurface ? Colors.transparent : Colors.black,
    body: MouseRegion(cursor: showControls ? SystemMouseCursors.basic : SystemMouseCursors.none,
      onHover: (event) => _pointerMoved(event.position),
      child: Stack(children: [
      // The window caption is outside the route. Keep the Windows video
      // texture fitted to the same full client bounds as the native HDR host
      // so removing/restoring the caption doesn't re-fit the picture.
      Positioned(
        top: Platform.isWindows && !activeItem.isAudio && textureSurface &&
                !nativeSurface && !cinemaFullscreen.value
            ? -desktopWindowCaptionHeight : 0,
        left: 0, right: 0, bottom: 0,
        child: activeItem.isAudio
        ? DecoratedBox(
            decoration: const BoxDecoration(gradient: RadialGradient(
              colors: [Color(0xFF29243E), Color(0xFF090A0E)], radius: 1.1)),
            child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 210, height: 210,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(colors: [Color(0xFF51466F), Color(0xFF24202F)]),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 36, offset: Offset(0, 18))]),
                child: const Icon(Icons.album_rounded, size: 112, color: _accent)),
              const SizedBox(height: 26),
              Text(activeItem.name, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(activeItem.subtitle, style: const TextStyle(color: _muted, fontSize: 14)),
            ])),
          )
        : nativeSurface && hdrController != null
          ? HdrVideo(controller: hdrController!)
          : textureSurface ? Video(controller: video, fit: BoxFit.contain, controls: NoVideoControls)
          : const ColoredBox(color: Colors.black)),
      Positioned.fill(child: PlaybackSurfaceGestures(
        onSingleTap: _toggleControls, onDoubleTap: _togglePlaying,
        onScroll: (direction) => unawaited(_setVolume(player.state.volume + direction * 5, notify: true)),
        onPointerDown: (position) { lastPointer = position; playerFocus.requestFocus(); })),
      // libmpv composites subtitles into the video output. The video controls
      // already have their own backing and must not dim that output.
      if (activeItem.isAudio)
        Positioned.fill(child: IgnorePointer(child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180), opacity: showControls ? 1 : 0,
          child: const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0xB8000000), Colors.transparent, Colors.transparent, Color(0xB8000000)],
            stops: [0, .19, .72, 1])))))),
      if (!widget.item.isAudio)
        Positioned.fill(child: VideoPlaybackArtwork(
          key: ValueKey(_exitCover),
          image: _entryArtwork,
          visible: !_entryPictureShown || _exitCover,
          animate: !_exitCover,
          onRevealed: _onEntryRevealed,
        )),
      if (controlFeedback != null) Positioned.fill(child: IgnorePointer(child: Center(
        child: _feedbackChip(controlFeedback!)))),
      Positioned(top: 0, left: 0, right: 0, child: _controlOverlay('top',
        child: VideoPlaybackHeader(
          title: activeItem.name,
          isAudio: activeItem.isAudio,
          subtitle: activeItem.subtitle,
          playMethod: ready && plan != null
              ? plan!.videoDelivery(serverPath: false).label : null,
          usingTranscode: false,
          canControl: canControl,
          loadingNotice: !activeItem.isAudio && !_entryPictureShown &&
              !_returning && error == null
              ? const VideoPlaybackLoadingNotice() : null,
          onBack: _backFromPlayer,
          onInfo: _showPlaybackInfo,
        ))),
      if (_segmentEntry == _entryAttempt && _canReadSegments &&
          !_exitCover && _entryPictureShown && !controlHolds.contains('panel'))
        Positioned(right: 24, bottom: 126, child: _segmentButton(_entryAttempt)),
      Positioned(left: 0, right: 0, bottom: 0, child: _controlOverlay('bottom',
        child: VideoPlaybackControlBar(
          ready: ready,
          error: error,
          syncError: syncError,
          canControl: canControl,
          isAudio: activeItem.isAudio,
          isEpisode: activeItem.type == 'Episode',
          fullscreen: cinemaFullscreen.value,
          timelineKey: ValueKey('${activeItem.id}:${plan?.mediaSourceId}'),
          timelineOffset: Duration.zero,
          trickplay: _trickplayEntry == _entryAttempt ? _trickplay : null,
          position: (stream: player.stream.position, initial: player.state.position),
          duration: (stream: player.stream.duration, initial: player.state.duration),
          playing: (stream: player.stream.playing, initial: player.state.playing),
          volumeStream: player.stream.volume,
          readVolume: () => player.state.volume,
          format: _format,
          onSeek: (value) => unawaited(_seekTo(value)),
          onScrubbing: (held) => _holdControls('timeline', held),
          onVolume: (value) => unawaited(_setVolume(value)),
          onAdjustingVolume: (held) => _holdControls('volume', held),
          onRetry: () { _resetPlaybackRecovery(); unawaited(_start()); },
          onRewind: () => _skip(-10),
          onForward: () => _skip(10),
          onTogglePlaying: _togglePlaying,
          onMute: _mute,
          onNext: _advance,
          onChooseEpisode: activeItem.seriesId == null ? null : () => _fromTool(DesktopPlaybackTool.episode, _chooseEpisode),
          onChooseAudioTrack: () => _fromTool(DesktopPlaybackTool.audio, _chooseAudioTrack),
          onChooseSubtitleTrack: () => _fromTool(DesktopPlaybackTool.subtitle, _chooseSubtitleTrack),
          onSpeed: () => _fromTool(DesktopPlaybackTool.speed, _showSpeed),
          onOutput: () => _fromTool(DesktopPlaybackTool.output, _showOutput),
          onSettings: () => _fromTool(DesktopPlaybackTool.settings, _showSettings),
          onFullscreen: _toggleFullscreen,
          toolKeys: _toolKeys,
          audioQueue: activeItem.isAudio && playQueue.length > 1 ? (
            shuffle: musicQueue.shuffle,
            repeat: musicQueue.repeat,
            onPrevious: () => _advance(backwards: true),
            onShuffle: () => setState(() => musicQueue.shuffle = !musicQueue.shuffle),
            onRepeat: () => setState(() => musicQueue.repeat =
                RepeatMode.values[(musicQueue.repeat.index + 1) % RepeatMode.values.length]),
            onQueue: () => _fromTool(DesktopPlaybackTool.queue, _showQueue),
          ) : null,
        ))),
    ])),
  )));

  Widget _feedbackChip(String message) {
    final contents = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Text(message,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
    );
    return activeItem.isAudio
        ? DecoratedBox(
            decoration: BoxDecoration(color: Colors.black87,
                borderRadius: BorderRadius.circular(12)),
            child: contents)
        : CinemaThemed(child: DesktopPlaybackGlass(radius: 12, child: contents));
  }

  Widget _controlOverlay(String region, {required Widget child}) => IgnorePointer(
    ignoring: !showControls || _returning,
    child: AnimatedOpacity(
      duration: _returning ? Duration.zero : const Duration(milliseconds: 180),
      opacity: showControls && !_returning ? 1 : 0,
      child: MouseRegion(
        onEnter: (_) {
          if (showControls && !cinemaFullscreen.transitioning && !_returning) {
            _holdControls(region, true);
          }
        },
        onExit: (_) => _holdControls(region, false),
        child: activeItem.isAudio ? child : CinemaThemed(child: child))));

  Future<void> _toggleFullscreen() => _changeFullscreen(!cinemaFullscreen.value);

  Future<void> _paintFullscreenFrame() =>
      WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(milliseconds: 80), onTimeout: () {});

  Future<void> _changeFullscreen(bool target) async {
    if (_returning || cinemaFullscreen.transitioning ||
        cinemaFullscreen.value == target) {
      return;
    }
    final change = cinemaFullscreen.set(target,
      animate: !MediaQuery.disableAnimationsOf(context));
    _fullscreenChange = change;
    try {
      await change;
    } catch (_) {
      if (mounted && !_returning) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('全屏切换失败，请重试')));
      }
    } finally {
      _fullscreenChange = null;
      _scheduleHide();
    }
  }
}

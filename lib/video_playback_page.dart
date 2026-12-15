import 'dart:async';
import 'dart:io' show Platform;

// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_hdr/media_kit_hdr.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'cinema_palette.dart';
import 'fullscreen_controller.dart';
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
import 'video_pcm_recovery.dart';
import 'video_picture_diagnostic.dart';
import 'video_picture_geometry.dart';
import 'video_picture_preset.dart';
import 'video_picture_preset_store.dart';
import 'video_playback_chrome.dart';
import 'video_playback_host.dart';
import 'video_playback_loading.dart';
import 'video_playback_panels.dart';
import 'video_chapters.dart';
import 'video_segments.dart';
import 'video_secondary_subtitle.dart';
import 'video_trickplay.dart';
import 'video_playback_reporting.dart';
import 'video_playback_session.dart';
import 'video_tone_mapping.dart';
import 'video_upscaling.dart';
import 'windows_video_handoff.dart';

const _accent = CinemaPalette.accent;
const _muted = CinemaPalette.muted;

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
  late final _videoMode = widget.item.isAudio
      ? VideoPlaybackMode.originalPreferred : PlaybackPreferences.videoMode;
  bool get _forceOriginal => _videoMode.directPlayOnly;
  late final _videoAudioAccess = PlaybackPreferences.videoAudioAccess;
  String? _windowsAudioRequest;
  String? _hdmiAudioRequest;
  bool _recoveringPcm = false;

  late final _session = VideoPlaybackSession(
    initialItem: widget.item,
    refresh: (item) => widget.api.refreshPlaybackItem(item),
    negotiate: (item) => widget.api.negotiateSources(item,
      directPlayOnly: _forceOriginal, maxStreamingBitrate: _videoMode.maxStreamingBitrate),
    directPlayOnly: _forceOriginal,
    readPosition: () => player.state.position,
  );
  JellyfinItem get activeItem => _session.item;
  PlaybackPlan? get plan => _session.plan;
  List<PlaybackPlan> get sources => _session.sources;
  bool get usingTranscode => _session.usingTranscode;
  Duration get playbackOffset => _session.offset;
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
  bool _applyingPicturePreset = false;
  bool _savingStartupPicturePreset = false;
  bool _loadedStartupPicturePreset = false;
  static const _picturePresetStore = VideoPicturePresetStore();
  String? _originalUpscaling;
  String? _originalDownscaling;
  VideoDownscaling _lastDownscalingChoice = VideoDownscaling.original;
  String? _originalChroma;
  VideoChromaScaling _lastChromaChoice = VideoChromaScaling.original;
  VideoDebanding? _originalDebanding;
  String? _originalDitherDepth;
  VideoDithering _lastDitheringChoice = VideoDithering.original;
  bool _entryPictureShown = false;
  bool _returning = false;
  bool _exitCover = false;
  int _entryAttempt = 0;
  int? _segmentEntry, _trickplayEntry;
  TrickplayPreviewSource? _trickplay;
  List<VideoSegment> _segments = const [];
  Completer<void>? _entryReveal;
  late final _entryArtwork = NetworkImage(
    widget.api.backdropUrl(widget.item.seriesId ?? widget.item.id).toString(),
    headers: widget.api.mediaHeaders,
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
  bool fallbackAttempted = false;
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
      enabled: PlaybackPreferences.highBitrateVideoCache,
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
    await _setEngineProperty('tone-mapping', VideoToneMapping.automatic.mpvValue);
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
    if (!mounted || disposed || !controlsVisible ||
        !canHideControls(playing: player.state.playing, ready: canControl,
          hasError: error != null, held: controlHolds.isNotEmpty)) {
      return;
    }
    controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !disposed && canHideControls(playing: player.state.playing,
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

  Future<void> _leaveFullscreen() async {
    try { await cinemaFullscreen.set(false); } catch (_) { /* A native window may already be closing. */ }
  }

  void _fullscreenChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_applySubtitleSafeArea());
    });
  }

  Future<void> _backFromPlayer() async {
    if (_returning) return;
    setState(() => _returning = true);
    await _stopAndSave();
    if (!mounted) return;
    // Keep an opaque Flutter frame above the native window until the detail
    // route takes over. _detachVideoHost preserves the desktop flash fix.
    final controller = hdrController;
    if (controller != null) {
      if (Platform.isWindows && nativeSurface) {
        setState(() => _exitCover = true);
      }
      await _detachVideoHost(controller);
      hdrController = null;
      if (mounted) setState(() => nativeSurface = false);
      _host.setNativeVideoVisible(false);
    }
    await _leaveFullscreen();
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<T?> _sidePanel<T>(Widget child, {double width = 490}) {
    _revealControls();
    return _withPanel(() => showDialog<T>(context: context, barrierColor: Colors.black45,
      builder: (ctx) => Dialog(alignment: Alignment.centerRight,
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: const Color(0xFF171920),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(width: width, height: MediaQuery.sizeOf(ctx).height * .86, child: child))));
  }

  Future<void> _showPlaybackInfo() async {
    if (!ready || opening || advancing) return;
    await _sidePanel<void>(PlaybackInfoPanel(player: player, api: widget.api, plan: plan,
      transcoding: usingTranscode, mode: _videoMode, hdrController: hdrController,
      nativeSurface: nativeSurface, windowsAudioRequest: _windowsAudioRequest,
      hdmiAudioRequest: _hdmiAudioRequest, playbackGeneration: () => _entryAttempt));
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
      width: 530,
    );
    if (choice == null || choice.id == activeItem.id || !mounted || opening || advancing) return;
    setState(() => advancing = true);
    try { await _switchTo(choice); }
    catch (e) { if (mounted) setState(() => error = '切换剧集失败：$e'); }
    finally { if (mounted) { setState(() => advancing = false); _revealControls(); } }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cinemaFullscreen.addListener(_fullscreenChanged);
    // Avoid simultaneous audio from the persistent mini-player and a video.
    unawaited(_host.stopMusic());
    _host.setProgressFlusher(_stopAndSave);
    subscriptions.add(player.stream.playing.listen((_) => _revealControls()));
    subscriptions.add(player.stream.error.listen((message) {
      if (disposed || stopReported || _host.isClosing) return;
      if (opening || rendererStarting) {
        if ((plan?.needsDolbyVisionDecodeRecovery == true && !usingTranscode) ||
            _isHardwareDecodeError(message)) {
          openingPlaybackError = message;
        }
        return;
      }
      if (_canRetrySoftware &&
          ((plan?.needsDolbyVisionDecodeRecovery == true && !usingTranscode) ||
            _isHardwareDecodeError(message))) {
        _recoverPlayback(() => _retryWithSoftware(_reportPosition(),
          forceTranscode: usingTranscode));
      } else if (!_forceOriginal && plan?.isDolbyVision == true && !usingTranscode && !fallbackAttempted) {
        final failedPlan = plan!;
        _recoverPlayback(() async {
          if (usingTranscode || fallbackAttempted) return;
          fallbackAttempted = true;
          opening = true;
          try {
            await _fallbackDolby(failedPlan, _reportPosition());
          } catch (_) {
            opening = false;
            rendererStarting = false;
            rethrow;
          }
        });
      } else if (!_forceOriginal && plan?.canFallback == true && !usingTranscode && !fallbackAttempted) {
        _recoverPlayback(() async {
          if (usingTranscode || fallbackAttempted) return;
          fallbackAttempted = true;
          await _openPlan(forceTranscode: true);
        });
      } else if (mounted) {
        setState(() => error = _forceOriginal ? '强制原画播放失败：$message' : message);
      }
    }));
    subscriptions.add(player.stream.completed.listen((completed) {
      if (completed && !disposed && !advancing) unawaited(_advance(completed: true));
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

  Future<void> _detachVideoHost(HdrVideoController controller) async {
    if (Platform.isWindows && mounted && nativeSurface) {
      await detachWindowsVideoHost(
        cover: () {
          setState(() => nativeSurface = false);
          _host.setNativeVideoVisible(false);
        },
        afterFrame: () => WidgetsBinding.instance.endOfFrame,
        detach: controller.detach,
      );
    } else {
      await controller.detach();
    }
  }

  Future<void> _useTexture() async {
    nativeUnavailable = true;
    final baseline = _originalUpscaling;
    _originalUpscaling = null;
    if (baseline != null) await _setEngineProperty('scale', baseline);
    final downscaling = _originalDownscaling;
    _originalDownscaling = null;
    _lastDownscalingChoice = VideoDownscaling.original;
    if (downscaling != null) await _setEngineProperty('dscale', downscaling);
    final chroma = _originalChroma;
    _originalChroma = null;
    _lastChromaChoice = VideoChromaScaling.original;
    if (chroma != null) await _setEngineProperty('cscale', chroma);
    final deband = _originalDebanding;
    _originalDebanding = null;
    if (deband != null) await _setEngineProperty('deband', deband.mpvValue);
    final ditherDepth = _originalDitherDepth;
    _originalDitherDepth = null;
    _lastDitheringChoice = VideoDithering.original;
    if (ditherDepth != null) await _setEngineProperty('dither-depth', ditherDepth);
    await _setEngineProperty('tone-mapping', VideoToneMapping.automatic.mpvValue);
    final controller = hdrController;
    if (controller != null) await _detachVideoHost(controller);
    hdrController = null;
    if (disposed || stopReported || _host.isClosing) return;
    setState(() { nativeSurface = false; textureSurface = true; });
    _host.setNativeVideoVisible(false);
    // Let the fallback Video initialize before opening its stream.
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _retryWithSoftware(Duration position, {required bool forceTranscode}) async {
    if (disposed || stopReported || _host.isClosing ||
        !_decode.trySoftware(PlaybackPreferences.hardwareAcceleration)) {
      return;
    }
    await _openPlan(forceTranscode: forceTranscode, resumeOverride: position);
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
      '强制原画：当前设备无法直接渲染这个杜比视界版本，未请求服务器转码。';

  Future<void> _fallbackDolby(PlaybackPlan original, Duration position) async {
    if (_forceOriginal) throw StateError(_dolbyOriginalError);
    final choices = await widget.api.negotiateSources(activeItem,
      forceVideoTranscode: true, startAt: position, maxStreamingBitrate: _videoMode.maxStreamingBitrate);
    if (disposed || stopReported || _host.isClosing) return;
    final matching = choices.where((p) => p.mediaSourceId == original.mediaSourceId).toList();
    if (matching.isEmpty || matching.first.transcodeUrl == null) {
      throw StateError('当前设备无法使用杜比视界渲染，服务器未提供兼容转码');
    }
    if (!_session.replacePlan(original, matching.first)) return;
    unawaited(_reporting.end(original, position: position));
    if (disposed || stopReported || _host.isClosing) return;
    await _openPlan(forceTranscode: true, resumeOverride: position);
  }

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

  void _onEntryRevealed() {
    final reveal = _entryReveal;
    if (reveal != null && !reveal.isCompleted) reveal.complete();
  }

  Future<void> _revealEntryPicture(int attempt, {required bool native}) async {
    bool current() => _currentEntry(attempt) && !_entryPictureShown;
    if (!current()) return;

    try {
      if (native) {
        final engine = player.platform;
        if (engine is NativePlayer) {
          final rendered = await waitForNativeVideoPicture(
            readPasses: () => engine.getProperty('vo-passes'),
            isCurrent: current,
          );
          // Not all native outputs expose pass timings. The native output
          // startup check already succeeded; use it as a bounded fallback.
          if (!rendered && !current()) return;
        }
      } else {
        await video.waitUntilFirstFrameRendered
            .timeout(const Duration(seconds: 3));
      }
    } catch (_) {
      // Don't leave a permanent curtain if the renderer never publishes its
      // notification. The existing playback error/retry remains available.
    }
    if (!current()) return;
    // Keep the cover for the frame scheduling the texture/host update.
    WidgetsBinding.instance.ensureVisualUpdate();
    await WidgetsBinding.instance.endOfFrame;
    if (!current()) return;
    if (openingPlaybackError != null) throw StateError(openingPlaybackError!);

    final reveal = Completer<void>();
    _entryReveal = reveal;
    setState(() => _entryPictureShown = true);
    try {
      // Normally onEnd follows the fade. Also allow reduced-motion / hidden
      // windows to proceed when Flutter next paints a frame.
      await reveal.future.timeout(const Duration(milliseconds: 450),
        onTimeout: () {});
      if (!_currentEntry(attempt)) return;
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      if (identical(_entryReveal, reveal)) _entryReveal = null;
    }
  }

  Future<void> _openPlan({bool forceTranscode = false, Duration? resumeOverride}) async {
    if (disposed || _host.isClosing) return;
    final attempt = _session.beginOpen(
      forceTranscode: forceTranscode, resumeOverride: resumeOverride);
    if (attempt == null) return;
    final entryAttempt = ++_entryAttempt;
    final selection = attempt.plan;
    final target = attempt.target;
    final seekTo = attempt.resume;
    final engineStart = attempt.engineStart;
    // Prime the first frame without playing audio or skipping the opening
    // dialogue behind the artwork. Subsequent opens do not use this curtain.
    final holdForEntry = !activeItem.isAudio && !_entryPictureShown;
    opening = true;
    openingPlaybackError = null;
    if (mounted) setState(() { ready = false; error = null; });
    try {
      rendererStarting = true;
      final native = await _prepareOutput();
      if (disposed || stopReported || _host.isClosing) return;
      if (!native && !usingTranscode && selection.isDolbyVision) {
        fallbackAttempted = true;
        await _fallbackDolby(selection, seekTo);
        return;
      }
      // Native/texture output initialization may change the decoder option.
      await _applyDecoderChoice();
      if (disposed || stopReported || _host.isClosing) return;
      // Let mpv apply its start position during opening, not an early seek
      // that can be discarded while the media is still loading.
      await player.open(Media(target.toString(), httpHeaders: widget.api.mediaHeaders,
        start: engineStart > Duration.zero ? engineStart : null),
        play: !holdForEntry);
      if (disposed || stopReported || _host.isClosing) return;
      if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
      if (nativeSurface && hdrController != null && !activeItem.isAudio) {
        // Wait until the demuxer has exposed a video track before probing the VO.
        if (!player.state.tracks.video.any((track) => isRealTrack(track.id))) {
          try { await player.stream.tracks.firstWhere((tracks) => tracks.video.any((track) => isRealTrack(track.id)))
            .timeout(const Duration(seconds: 8)); } on TimeoutException { /* Probe the actual output below. */ }
        }
        if (disposed || stopReported || _host.isClosing) return;
        final output = await hdrController!.awaitVideoOutput();
        if (disposed || stopReported || _host.isClosing) return;
        if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
        if (output != HdrOutputStart.started) {
          // Keep the native surface for the local P7 soft-decode attempt.
          // Detaching it first would force a server conversion on reopen.
          if (selection.isDolbyVisionProfile7 && !usingTranscode && _canRetrySoftware) {
            throw StateError('杜比视界 P7 原画未启动视频输出');
          }
          await player.pause();
          await _useTexture();
          if (disposed || stopReported || _host.isClosing) return;
          if (selection.isDolbyVision && !usingTranscode) {
            fallbackAttempted = true;
            await _fallbackDolby(selection, seekTo);
          } else {
            await _openPlan(forceTranscode: forceTranscode, resumeOverride: seekTo);
          }
          return;
        }
      }
      rendererStarting = false;
      if (selection.needsDolbyVisionDecodeRecovery && !usingTranscode) {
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
      }
      _session.markOpened();
      final method = usingTranscode ? 'Transcode' : selection.playMethod;
      final position = seekTo > Duration.zero ? seekTo : _reportPosition();
      opening = false;
      if (mounted) {
        setState(() => ready = true);
        _revealControls();
      }
      _reporting.begin(selection, position: position,
        paused: !player.state.playing, playMethod: method);
      heartbeat ??= PlaybackReporter.heartbeat(_reportProgress);
      unawaited(_readSegments(entryAttempt));
      unawaited(_readTrickplay(entryAttempt, selection));
    } catch (e) {
      rendererStarting = false;
      opening = false;
      if (disposed || stopReported || _host.isClosing) return;
      if (_forceOriginal) {
        if (_canRetrySoftware && (_isHardwareDecodeError(e) ||
            (selection.needsDolbyVisionDecodeRecovery && !e.toString().contains(_dolbyOriginalError)))) {
          await _retryWithSoftware(seekTo, forceTranscode: false);
        } else if (mounted) {
          final message = e.toString();
          setState(() => error = message.contains(_dolbyOriginalError)
            ? _dolbyOriginalError : '强制原画播放失败：$message');
        }
        return;
      }
      if (selection.needsDolbyVisionDecodeRecovery && !usingTranscode) {
        if (_canRetrySoftware) {
          await _retryWithSoftware(seekTo, forceTranscode: false);
        } else if (!fallbackAttempted) {
          fallbackAttempted = true;
          try { await _fallbackDolby(selection, seekTo); } catch (fallbackError) {
            if (mounted) setState(() => error = '$fallbackError');
          }
        } else if (mounted) {
          setState(() => error = '$e');
        }
      } else if (_isHardwareDecodeError(e) && _canRetrySoftware) {
        await _retryWithSoftware(seekTo, forceTranscode: usingTranscode);
      } else if (!usingTranscode && selection.isDolbyVision && !fallbackAttempted) {
        fallbackAttempted = true;
        try { await _fallbackDolby(selection, seekTo); } catch (fallbackError) {
          if (mounted) setState(() => error = '$fallbackError');
        }
      } else if (!usingTranscode && selection.canFallback && !fallbackAttempted) {
        fallbackAttempted = true;
        await _openPlan(forceTranscode: true, resumeOverride: seekTo);
      } else if (mounted) {
        setState(() => error = '$e');
      }
    }
  }

  Future<void> _reportProgress() async {
    if (opening || stopReported || _host.isClosing) return;
    _reporting.progress(position: _reportPosition(), paused: !player.state.playing);
  }

  Duration _reportPosition() => _session.position();

  Future<void> _stopAndSave() => _session.close(() async {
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
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      unawaited(_reportProgress());
    } else if (state == AppLifecycleState.resumed) {
      _revealControls();
    }
  }

  @override
  void dispose() {
    disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    cinemaFullscreen.removeListener(_fullscreenChanged);
    if (!_host.isClosing && (cinemaFullscreen.value || cinemaFullscreen.transitioning)) unawaited(_leaveFullscreen());
    _host.setProgressFlusher(null);
    controlsTimer?.cancel();
    feedbackTimer?.cancel();
    playerFocus.dispose();
    heartbeat?.cancel();
    unawaited(_stopAndSave());
    for (final subscription in subscriptions) { subscription.cancel(); }
    final controller = hdrController;
    if (nativeSurface) WidgetsBinding.instance.addPostFrameCallback((_) => _host.setNativeVideoVisible(false));
    unawaited(() async {
      if (controller != null) await controller.detach();
      await player.dispose();
    }());
    super.dispose();
  }

  Future<void> _showQueue() async {
    final selected = await _withPanel(() => showModalBottomSheet<int>(context: context,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('当前专辑播放队列')),
        for (var i = 0; i < playQueue.length; i++)
          ListTile(selected: i == queueIndex,
            leading: Text('${i + 1}'), title: Text(playQueue[i].name),
            onTap: () => Navigator.pop(ctx, i)),
      ]))));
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
    fallbackAttempted = false;
    openingPlaybackError = null;
    _decode.reset();
    if (mounted) setState(() { error = null; syncError = null; ready = false; });
  }

  Future<void> _switchTo(JellyfinItem target, {bool restart = false}) =>
    _selectItem(() async => target, restart: restart);

  Future<void> _chooseSource() async {
    if (sources.length <= 1) return;
    final choice = await _withPanel(() => showModalBottomSheet<PlaybackPlan>(context: context,
      builder: (ctx) => buildPlaybackSourcePanel(ctx,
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
      metadataPlan: usingTranscode ? null : plan,
      onSelect: player.setAudioTrack,
    )));
  }

  Future<void> _chooseSubtitleTrack() async {
    final available = player.state.tracks.subtitle.where((t) => isRealTrack(t.id)).toList();
    final selectedId = player.state.track.subtitle.id;
    await _sidePanel<void>(Builder(builder: (ctx) => buildPlaybackSubtitlePanel(ctx,
      available: available,
      selectedId: selectedId,
      metadataPlan: usingTranscode ? null : plan,
      externalSubtitles: plan?.externalSubtitles ?? const [],
      onSelect: _setMainSubtitle,
      onExternal: _loadExternalSubtitle,
    )));
  }

  bool get _hasSecondarySubtitlePath => canControl && nativeSurface &&
      !usingTranscode && !activeItem.isAudio && player.platform is NativePlayer;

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

  Future<VideoToneMapping?> _currentToneMapping(NativePlayer engine) async {
    if (!nativeSurface || activeItem.isAudio) return null;
    try {
      final renderer = await engine.getProperty('current-vo')
          .timeout(const Duration(milliseconds: 600));
      final option = await engine.getProperty('tone-mapping')
          .timeout(const Duration(milliseconds: 600));
      return VideoToneMapping.fromEngine(renderer, option);
    } catch (_) {
      return null;
    }
  }

  Future<void> _choosePictureSettings() async {
    final engine = player.platform;
    final previous =
        engine is NativePlayer ? await _currentToneMapping(engine) : null;
    if (!mounted || !canControl) return;
    final choice = await _sidePanel<VideoToneMapping>(Builder(builder: (ctx) =>
        buildPlaybackPicturePanel(ctx, current: previous)));
    if (choice == null || choice == previous || engine is! NativePlayer ||
        !mounted || !canControl || !nativeSurface) {
      return;
    }
    try {
      await engine.setProperty('tone-mapping', choice.mpvValue)
          .timeout(const Duration(seconds: 1));
      if (await _currentToneMapping(engine) != choice) {
        throw StateError('tone-mapping not confirmed');
      }
      if (mounted && canControl) _showFeedback('色调映射：${choice.label}');
    } catch (_) {
      if (mounted && canControl) _showFeedback('未能确认色调映射切换');
    }
  }

  Future<String?> _readGpuNextOption(NativePlayer engine, String property) async {
    if (!nativeSurface || activeItem.isAudio) return null;
    try {
      const timeout = Duration(milliseconds: 600);
      final renderer = await engine.getProperty('current-vo').timeout(timeout);
      if (renderer.trim() != 'gpu-next') return null;
      final value = (await engine.getProperty(property).timeout(timeout)).trim();
      return value.isEmpty || value.toLowerCase() == 'n/a' ? null : value;
    } catch (_) {
      return null;
    }
  }

  Future<void> _chooseDownscaling() async {
    final engine = player.platform;
    if (engine is! NativePlayer) return;
    final attempt = _entryAttempt;
    bool current() => mounted && canControl && nativeSurface &&
        attempt == _entryAttempt;
    final actual = await _readGpuNextOption(engine, 'dscale');
    if (actual == null || !current()) return;
    final baseline = _originalDownscaling ?? actual;
    final choice = await _sidePanel<VideoDownscaling>(Builder(builder: (ctx) =>
        buildPlaybackDownscalingPanel(ctx,
          original: baseline, current: actual, lastChoice: _lastDownscalingChoice)));
    if (choice == null || !current()) return;
    final requested = choice.resolve(baseline);
    _originalDownscaling ??= baseline;
    try {
      if (requested != actual) {
        await engine.setProperty('dscale', requested)
            .timeout(const Duration(seconds: 1));
        if (await _readGpuNextOption(engine, 'dscale') != requested) {
          throw StateError('dscale not confirmed');
        }
      }
      if (current()) {
        _lastDownscalingChoice = choice;
        _showFeedback('画面缩小：${choice.label}');
      }
    } catch (_) {
      if (current()) _showFeedback('未能确认缩小算法切换');
    }
  }

  Future<void> _chooseUpscaling() async {
    final engine = player.platform;
    final attempt = _entryAttempt;
    final current = engine is NativePlayer ? await _readGpuNextOption(engine, 'scale') : null;
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final baseline = _originalUpscaling ?? current;
    final choice = await _sidePanel<VideoUpscaling>(Builder(builder: (ctx) =>
        buildPlaybackUpscalingPanel(ctx, original: baseline, current: current)));
    if (choice == null || baseline == null || engine is! NativePlayer ||
        !mounted || !canControl || !nativeSurface || attempt != _entryAttempt) {
      return;
    }
    final requested = choice.resolve(baseline);
    if (requested == current) return;
    _originalUpscaling = baseline;
    try {
      await engine.setProperty('scale', requested)
          .timeout(const Duration(seconds: 1));
      if (await _readGpuNextOption(engine, 'scale') != requested) {
        throw StateError('scale not confirmed');
      }
      if (mounted && canControl) _showFeedback('放大算法：${choice.label}');
    } catch (_) {
      if (mounted && canControl) _showFeedback('未能确认放大算法切换');
    }
  }

  Future<void> _chooseDebanding() async {
    final engine = player.platform;
    final attempt = _entryAttempt;
    final current = engine is NativePlayer
        ? VideoDebanding.fromEngine(await _readGpuNextOption(engine, 'deband'))
        : null;
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final choice = await _sidePanel<VideoDebanding>(Builder(builder: (ctx) =>
        buildPlaybackDebandingPanel(ctx, current: current)));
    if (choice == null || current == null || choice == current ||
        engine is! NativePlayer || !mounted || !canControl || !nativeSurface ||
        attempt != _entryAttempt) {
      return;
    }
    _originalDebanding ??= current;
    try {
      await engine.setProperty('deband', choice.mpvValue)
          .timeout(const Duration(seconds: 1));
      if (await _readGpuNextOption(engine, 'deband') != choice.mpvValue) {
        throw StateError('deband not confirmed');
      }
      if (mounted && canControl && attempt == _entryAttempt) {
        _showFeedback(choice.label);
      }
    } catch (_) {
      if (mounted && canControl && attempt == _entryAttempt) {
        _showFeedback('未能确认去色带切换');
      }
    }
  }

  Future<void> _chooseDithering() async {
    final engine = player.platform;
    final attempt = _entryAttempt;
    final current = engine is NativePlayer
        ? VideoDithering.normalize(await _readGpuNextOption(engine, 'dither-depth'))
        : null;
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final baseline = _originalDitherDepth ?? current;
    final choice = await _sidePanel<VideoDithering>(Builder(builder: (ctx) =>
        buildPlaybackDitheringPanel(ctx, original: baseline, current: current,
          lastChoice: _lastDitheringChoice)));
    if (choice == null || current == null || baseline == null ||
        engine is! NativePlayer || !mounted || !canControl || !nativeSurface ||
        attempt != _entryAttempt) {
      return;
    }
    final requested = choice.resolve(baseline);
    _originalDitherDepth ??= baseline;
    try {
      if (requested != current) {
        await engine.setProperty('dither-depth', requested)
            .timeout(const Duration(seconds: 1));
        final actual = VideoDithering.normalize(
            await _readGpuNextOption(engine, 'dither-depth'));
        if (actual != requested) throw StateError('dither-depth not confirmed');
      }
      if (mounted && canControl && attempt == _entryAttempt) {
        _lastDitheringChoice = choice;
        _showFeedback('输出抖动：${choice.label}');
      }
    } catch (_) {
      if (mounted && canControl && attempt == _entryAttempt) {
        _showFeedback('未能确认输出抖动切换');
      }
    }
  }

  Future<String?> _readGpuNextChroma(NativePlayer engine) async {
    if (!nativeSurface || activeItem.isAudio) return null;
    try {
      const timeout = Duration(milliseconds: 600);
      final renderer = await engine.getProperty('current-vo').timeout(timeout);
      if (renderer.trim() != 'gpu-next') return null;
      // An empty cscale is a real setting (inherit scale). Check that the
      // option exists first, as media_kit also returns empty for a missing key.
      final kind = await engine.getProperty('option-info/cscale/type').timeout(timeout);
      if (kind.trim().toLowerCase() != 'choice') return null;
      final value = await engine.getProperty('options/cscale').timeout(timeout);
      return value.trim();
    } catch (_) {
      return null;
    }
  }

  Future<void> _chooseChromaScaling() async {
    final engine = player.platform;
    final attempt = _entryAttempt;
    final current = engine is NativePlayer ? await _readGpuNextChroma(engine) : null;
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final baseline = _originalChroma ?? current;
    final choice = await _sidePanel<VideoChromaScaling>(Builder(builder: (ctx) =>
        buildPlaybackChromaPanel(ctx, original: baseline, current: current,
          lastChoice: _lastChromaChoice)));
    if (choice == null || current == null || baseline == null ||
        engine is! NativePlayer || !mounted || !canControl || !nativeSurface ||
        attempt != _entryAttempt) {
      return;
    }
    final requested = choice.resolve(baseline);
    _originalChroma ??= baseline;
    try {
      if (requested != current) {
        await engine.setProperty('cscale', requested)
            .timeout(const Duration(seconds: 1));
        if (await _readGpuNextChroma(engine) != requested) {
          throw StateError('cscale not confirmed');
        }
      }
      if (mounted && canControl && attempt == _entryAttempt) {
        _lastChromaChoice = choice;
        _showFeedback('色度重建：${choice.label}');
      }
    } catch (_) {
      if (mounted && canControl && attempt == _entryAttempt) {
        _showFeedback('未能确认色度重建切换');
      }
    }
  }

  Future<void> _choosePicturePreset() async {
    if (_applyingPicturePreset) return;
    final engine = player.platform;
    if (engine is! NativePlayer || !nativeSurface || !canControl) return;
    final attempt = _entryAttempt;
    bool current() =>
        mounted && nativeSurface && canControl && attempt == _entryAttempt;
    final selected = await _sidePanel<VideoPicturePreset>(Builder(
        builder: buildPlaybackPicturePresets));
    if (selected == null || !current() || _applyingPicturePreset) return;
    await _applyPicturePresetToEngine(engine, selected, current);
  }

  Future<void> _applyStartupPicturePreset(int attempt) async {
    final engine = player.platform;
    if (_loadedStartupPicturePreset || !nativeSurface || engine is! NativePlayer) return;
    _loadedStartupPicturePreset = true;
    bool current() => _currentEntry(attempt) && nativeSurface;
    final selected = await _readStartupPicturePreset();
    if (selected == null || selected == VideoPicturePreset.original || !current()) return;
    await _applyPicturePresetToEngine(engine, selected, current, announce: false);
  }

  Future<VideoPicturePreset?> _readStartupPicturePreset() async {
    try {
      return await _picturePresetStore.load()
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {
      return null;
    }
  }

  Future<void> _chooseStartupPicturePreset(VideoPicturePreset saved) async {
    final attempt = _entryAttempt;
    bool current() => mounted && canControl && attempt == _entryAttempt;
    if (!current() || _savingStartupPicturePreset) return;
    final selected = await _sidePanel<VideoPicturePreset>(Builder(builder: (ctx) =>
        buildPlaybackStartupPicturePreset(ctx, saved: saved)));
    if (selected == null || selected == saved || !current() ||
        _savingStartupPicturePreset) {
      return;
    }
    _savingStartupPicturePreset = true;
    try {
      await _picturePresetStore.save(selected);
      if (!current()) return;
      _showFeedback(selected == VideoPicturePreset.original
          ? '下次播放不自动应用预设'
          : '已保存「${selected.label}」，下次播放时应用');
    } catch (_) {
      if (current()) _showFeedback('保存画质预设失败');
    } finally {
      _savingStartupPicturePreset = false;
    }
  }

  Future<void> _applyPicturePresetToEngine(
    NativePlayer engine,
    VideoPicturePreset selected,
    bool Function() current, {
    bool announce = true,
  }) async {
    _applyingPicturePreset = true;
    try {
      final scaleRead = _readGpuNextOption(engine, 'scale');
      final chromaRead = _readGpuNextChroma(engine);
      final debandRead = _readGpuNextOption(engine, 'deband');
      final scale = await scaleRead;
      final chroma = await chromaRead;
      final deband = VideoDebanding.fromEngine(await debandRead);
      if (!current()) return;
      if (scale == null || chroma == null || deband == null) {
        if (announce) {
          _showFeedback('当前渲染设置读取不完整，未应用预设');
        }
        return;
      }
      final previous = (scale: scale, chroma: chroma, deband: deband.mpvValue);
      final original = (
        scale: _originalUpscaling ?? scale,
        chroma: _originalChroma ?? chroma,
        deband: (_originalDebanding ?? deband).mpvValue,
      );
      final target = selected.resolve(original);
      _originalUpscaling ??= scale;
      _originalChroma ??= chroma;
      _originalDebanding ??= deband;
      final outcome = await applyPicturePreset(
        previous: previous,
        target: target,
        isCurrent: current,
        write: (option, value) async {
          await engine.setProperty(option, value)
              .timeout(const Duration(seconds: 1));
          final actual = option == 'cscale'
              ? await _readGpuNextChroma(engine)
              : await _readGpuNextOption(engine, option);
          return actual == value;
        },
      );
      if (!current()) return;
      switch (outcome) {
        case PicturePresetResult.applied:
          _lastChromaChoice = switch (selected) {
            VideoPicturePreset.original => VideoChromaScaling.original,
            VideoPicturePreset.detail => VideoChromaScaling.ewaLanczos,
            _ => VideoChromaScaling.bilinear,
          };
          if (announce) _showFeedback('画质预设：${selected.label}');
        case PicturePresetResult.restored:
          if (announce) _showFeedback('画质预设未应用，已恢复切换前的设置');
        case PicturePresetResult.recoveryUnconfirmed:
          _showFeedback('未能完整恢复，请在画质中心核对当前设置');
        case PicturePresetResult.interrupted:
          break;
      }
    } finally {
      _applyingPicturePreset = false;
    }
  }

  Future<void> _copyPictureDiagnostic(
      int attempt, Map<VideoPictureControl, String?> settings) async {
    final engine = player.platform;
    final entries = engine is NativePlayer
        ? await Future.wait([
            'current-vo',
            'video-target-params/gamma',
            'frame-drop-count',
            'decoder-frame-drop-count',
            ...VideoPictureGeometry.properties,
          ].map((key) async {
            try {
              final value = await engine.getProperty(key)
                  .timeout(const Duration(milliseconds: 600));
              return MapEntry(key, value);
            } catch (_) {
              return MapEntry(key, '');
            }
          }))
        : const <MapEntry<String, String>>[];
    if (!_currentEntry(attempt) || !canControl) return;
    final report = formatVideoPictureDiagnostic(
      probe: PlaybackProbe(Map.fromEntries(entries)),
      nativeSurface: nativeSurface,
      tone: settings[VideoPictureControl.tone],
      scale: settings[VideoPictureControl.scale],
      downscale: settings[VideoPictureControl.downscale],
      chroma: settings[VideoPictureControl.chroma],
      deband: settings[VideoPictureControl.deband],
      dither: settings[VideoPictureControl.dither],
    );
    try {
      await Clipboard.setData(ClipboardData(text: report));
      if (_currentEntry(attempt)) _showFeedback('已复制画质诊断');
    } catch (_) {
      if (_currentEntry(attempt)) _showFeedback('无法复制画质诊断');
    }
  }

  Future<void> _showPictureCenter() async {
    if (!canControl || activeItem.isAudio || _applyingPicturePreset) return;
    final attempt = _entryAttempt;
    final engine = player.platform;
    final saved = _readStartupPicturePreset();
    final current = <VideoPictureControl, String?>{};
    if (engine is NativePlayer && nativeSurface) {
      final tone = _currentToneMapping(engine);
      final scale = _readGpuNextOption(engine, 'scale');
      final downscale = _readGpuNextOption(engine, 'dscale');
      final chroma = _readGpuNextChroma(engine);
      final deband = _readGpuNextOption(engine, 'deband');
      final dither = _readGpuNextOption(engine, 'dither-depth');
      current.addAll({
        VideoPictureControl.tone: (await tone)?.label,
        VideoPictureControl.scale: await scale,
        VideoPictureControl.downscale: VideoDownscaling.settingLabel(await downscale),
        VideoPictureControl.chroma: VideoChromaScaling.settingLabel(await chroma),
        VideoPictureControl.deband: switch (VideoDebanding.fromEngine(await deband)) {
          VideoDebanding.on => '开启',
          VideoDebanding.off => '关闭',
          null => null,
        },
        VideoPictureControl.dither: VideoDithering.settingLabel(await dither),
      });
    }
    const presetInputs = [
      VideoPictureControl.scale,
      VideoPictureControl.chroma,
      VideoPictureControl.deband,
    ];
    if (presetInputs.every((key) => current[key] != null)) {
      current[VideoPictureControl.preset] = '默认、轻量、均衡、细节';
    }
    final startupPreset = await saved;
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final option = await _sidePanel<VideoPictureControl>(Builder(builder: (ctx) =>
        buildPlaybackPictureCenter(ctx, current: current,
          startup: startupPreset)));
    if (option == null || !mounted || !canControl || attempt != _entryAttempt) return;
    switch (option) {
      case VideoPictureControl.diagnostic:
        await _copyPictureDiagnostic(attempt, current);
      case VideoPictureControl.preset:
        await _choosePicturePreset();
      case VideoPictureControl.startup:
        if (startupPreset != null) await _chooseStartupPicturePreset(startupPreset);
      case VideoPictureControl.tone:
        await _choosePictureSettings();
      case VideoPictureControl.scale:
        await _chooseUpscaling();
      case VideoPictureControl.downscale:
        await _chooseDownscaling();
      case VideoPictureControl.chroma:
        await _chooseChromaScaling();
      case VideoPictureControl.deband:
        await _chooseDebanding();
      case VideoPictureControl.dither:
        await _chooseDithering();
    }
  }

  Future<void> _copyAudioDiagnostic(int attempt) async {
    final engine = player.platform;
    if (engine is! NativePlayer || !_currentEntry(attempt) || !canControl) {
      return;
    }
    final negotiated = plan?.videoDelivery(serverPath: usingTranscode);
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
    if (!_currentEntry(entry) || selected.item.isAudio || usingTranscode ||
        playbackOffset != Duration.zero) {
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
      !usingTranscode && playbackOffset == Duration.zero &&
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
        return FilledButton.tonalIcon(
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
      !usingTranscode && playbackOffset == Duration.zero &&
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
        currentRate: player.state.rate,
        hardwareAcceleration: PlaybackPreferences.hardwareAcceleration,
        multichannelAudio: PlaybackPreferences.multichannelAudio,
        hasMultipleSources: sources.length > 1,
        showPictureSettings: !activeItem.isAudio,
        showPcmRecovery: windowsVideoAudio,
        showAudioDiagnostic: windowsVideoAudio,
        showAudioTiming: windowsVideoAudio,
        showChapters: _canReadChapters,
        showSecondarySubtitle: _hasSecondarySubtitlePath,
      )));
    if (choice == null || !mounted || !canControl) return;
    if (choice.startsWith('rate:')) {
      final rate = double.parse(choice.substring(5));
      await player.setRate(rate);
      _showFeedback('播放速度 $rate×');
    } else if (choice == 'pcm-recovery') {
      await _recoverDefaultPcm();
    } else if (choice == 'audio-diagnostic') {
      await _copyAudioDiagnostic(settingsAttempt);
    } else if (choice == 'audio-timing') {
      await _showAudioTiming(settingsAttempt);
    } else if (choice == 'secondary-subtitle') {
      await _showSecondarySubtitle(settingsAttempt);
    } else if (choice == 'chapters') {
      if (_currentEntry(settingsAttempt)) await _showChapters();
    } else if (choice == 'output') {
      await _chooseAudioOutput();
    } else if (choice == 'picture-center') {
      await _showPictureCenter();
    } else if (choice == 'source') {
      await _chooseSource();
    } else {
      await _applyEngineSetting(choice);
    }
  }

  String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(bindings: {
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
        await _leaveFullscreen();
        _revealControls();
      } else {
        _hideControls();
      }
    },
  }, child: Focus(focusNode: playerFocus, autofocus: true, child: Scaffold(
    backgroundColor: nativeSurface ? Colors.transparent : Colors.black,
    body: MouseRegion(cursor: showControls ? SystemMouseCursors.basic : SystemMouseCursors.none,
      onHover: (event) => _pointerMoved(event.position),
      child: Stack(children: [
      Positioned.fill(child: activeItem.isAudio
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
      Positioned.fill(child: IgnorePointer(child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180), opacity: showControls ? 1 : 0,
        child: const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xB8000000), Colors.transparent, Colors.transparent, Color(0xB8000000)],
          stops: [0, .19, .72, 1])))))),
      if (!widget.item.isAudio)
        Positioned.fill(child: VideoPlaybackArtwork(
          image: _entryArtwork,
          visible: !_entryPictureShown || _exitCover,
          fading: !_exitCover,
          onRevealed: _onEntryRevealed,
        )),
      if (controlFeedback != null) Positioned.fill(child: IgnorePointer(child: Center(
        child: Container(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
          child: Text(controlFeedback!, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)))))),
      Positioned(top: 0, left: 0, right: 0, child: _controlOverlay('top',
        child: VideoPlaybackHeader(
          title: activeItem.name,
          isAudio: activeItem.isAudio,
          subtitle: activeItem.subtitle,
          playMethod: ready && plan != null
              ? plan!.videoDelivery(serverPath: usingTranscode).label : null,
          usingTranscode: usingTranscode,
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
          timelineKey: ValueKey('${activeItem.id}:${plan?.mediaSourceId}:$usingTranscode:$playbackOffset'),
          timelineOffset: usingTranscode ? playbackOffset : Duration.zero,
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
          onChooseEpisode: activeItem.seriesId == null ? null : _chooseEpisode,
          onChooseAudioTrack: _chooseAudioTrack,
          onChooseSubtitleTrack: _chooseSubtitleTrack,
          onSettings: _showSettings,
          onFullscreen: _toggleFullscreen,
          audioQueue: activeItem.isAudio && playQueue.length > 1 ? (
            shuffle: musicQueue.shuffle,
            repeat: musicQueue.repeat,
            onPrevious: () => _advance(backwards: true),
            onShuffle: () => setState(() => musicQueue.shuffle = !musicQueue.shuffle),
            onRepeat: () => setState(() => musicQueue.repeat =
                RepeatMode.values[(musicQueue.repeat.index + 1) % RepeatMode.values.length]),
            onQueue: _showQueue,
          ) : null,
        ))),
    ])),
  )));

  Widget _controlOverlay(String region, {required Widget child}) => IgnorePointer(
    ignoring: !showControls,
    child: AnimatedOpacity(duration: const Duration(milliseconds: 180),
      opacity: showControls ? 1 : 0,
      child: MouseRegion(
        onEnter: (_) { if (showControls) _holdControls(region, true); },
        onExit: (_) => _holdControls(region, false), child: child)));

  Future<void> _toggleFullscreen() async {
    _revealControls();
    try { await cinemaFullscreen.toggle(); }
    catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('全屏切换失败，请重试'))); }
  }
}

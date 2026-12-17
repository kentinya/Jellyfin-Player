import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/playback_reporter.dart';
import 'package:jellyfin_universal_player/video_playback_reporting.dart';
import 'package:jellyfin_universal_player/video_audio_timing.dart';
import 'package:jellyfin_universal_player/video_chapters.dart';
import 'package:jellyfin_universal_player/video_segments.dart';
import 'package:jellyfin_universal_player/video_trickplay.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'mobile_audio_diagnostics.dart';
import 'mobile_device_audio.dart';
import 'mobile_hdr_diagnostics.dart';
import 'mobile_network_recovery.dart';
import 'mobile_episode_picker.dart';
import 'mobile_playback_exit.dart';
import 'mobile_playback_smoothness.dart';
import 'mobile_source_policy.dart';
import 'mobile_startup_recovery.dart';
import 'mobile_secondary_subtitle.dart';
import 'mobile_subtitle_selection.dart';
import 'mobile_trickplay.dart';
import 'mobile_track_button.dart';
import 'mobile_video_options.dart';
import 'mobile_video_cache.dart';
import 'mobile_video_chrome.dart';

// Keep the conservative/default profile available to the Android baseline test.
final mobileVideoProfile = androidSourceProfile(MobileSourceMode.originalOnly);

class MobileVideoPage extends StatefulWidget {
  const MobileVideoPage({
    super.key,
    required this.api,
    required this.item,
    this.sourceMode = MobileSourceMode.originalOnly,
    this.highBitrateCache = false,
    this.hdr10Trial = false,
  });
  final JellyfinApi api;
  final JellyfinItem item;
  final MobileSourceMode sourceMode;
  final bool highBitrateCache;
  final bool hdr10Trial;

  @override
  State<MobileVideoPage> createState() => _MobileVideoPageState();
}

class _MobileVideoPageState extends State<MobileVideoPage>
    with WidgetsBindingObserver {
  late final _player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
  late final _video = VideoController(_player);
  late final _subtitles = MobileSubtitleSelection(
    apply: _applyPrimarySubtitle,
    isCurrent: () => _canUseTools,
  );
  late final MobileSecondarySubtitle? _secondary = _createSecondary();

  MobileSecondarySubtitle? _createSecondary() {
    final engine = _player.platform;
    if (engine is! NativePlayer) return null;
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
    await _secondary?.resetBeforePrimaryChange();
    if (_canUseTools) await _player.setSubtitleTrack(track);
  }

  late final _report = VideoPlaybackReporting(
    PlaybackReporter(widget.api),
    onSyncStatus: (_) {},
    canSend: () => widget.api.token != null,
  );
  late final StreamSubscription<String> _errors;
  late final StreamSubscription<bool> _playing;
  late final StreamSubscription<PlayerLog> _decoderLogs;
  late final StreamSubscription<VideoParams> _decodedFrames;
  final _startupRecovery = MobileStartupRecovery();
  final _startupClock = Stopwatch();
  Timer? _retryDelay, _retryDeadline;
  Future<void>? _openingFile;
  bool _retrying = false, _openingSoftware = false;
  bool _decoderErrorShown = false, _networkErrorShown = false;
  late final StreamSubscription<bool> _networkBuffering, _networkCompleted;
  late final StreamSubscription<Duration> _networkPosition;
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
  bool _opened = false, _background = false;
  String? _error;
  Future<void>? _exitReport;
  bool get _leaving => _exitReport != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Create the Android video output before loading any media.
    final _ = _video;
    _decoderLogs = _player.stream.log.listen(_onDecoderLog);
    _decodedFrames = _player.stream.videoParams.listen(_onVideoParams);
    _errors = _player.stream.error.listen(_onPlayerError);
    _networkBuffering = _player.stream.buffering.listen((buffering) {
      if (mounted && !_leaving && _waitingForConnection) setState(() {});
    });
    _networkPosition = _player.stream.position.listen((position) {
      if (mounted &&
          !_leaving &&
          _waitingForConnection &&
          !_player.state.buffering &&
          position > _networkWaitFrom + const Duration(milliseconds: 350)) {
        _clearConnectionWait();
      }
    });
    _networkCompleted = _player.stream.completed.listen((completed) {
      if (!completed || !mounted || _leaving || !_waitingForConnection) return;
      final truncated = MobileNetworkRecovery.prematureEnd(
          _player.state.position, _player.state.duration);
      _clearConnectionWait(failed: truncated);
    });

    _playing = _player.stream.playing.listen((playing) {
      if (_leaving) return;
      if (playing && _background) unawaited(_player.pause());
      final plan = _plan;
      if (widget.hdr10Trial || plan == null || !_opened || _retrying) return;
      if (playing && !_background) {
        _report.begin(plan,
            position: _position, paused: false, playMethod: _reportMethod);
      }
      _report.progress(position: _position, paused: !playing || _background);
    });
    unawaited(_open());
  }

  bool get _eligibleForStartupRecovery {
    final source = _source;
    return !widget.hdr10Trial &&
        source?.canUseOriginalTimelineFeatures == true &&
        source?.plan.videoTrack != null &&
        !source!.plan.tracks
            .any((track) => track.type == 'Video' && track.isHdr);
  }

  void _onDecoderLog(PlayerLog log) {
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
    if (MobileNetworkRecovery.transientFailure(message) &&
        _beginConnectionWait()) {
      return;
    }
    if (_waitingForConnection) _clearConnectionWait();

    final network = MobileStartupRecovery.networkFailure(message);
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
    final waited = _startupRecovery.pending;
    _startupRecovery.decodedFrame();
    _retryDelay?.cancel();
    _retryDeadline?.cancel();
    if (!_retrying && !_decoderErrorShown && !waited) return;
    setState(() {
      _retrying = false;
      _decoderErrorShown = false;
      _error = null;
    });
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

  Future<void> _openCurrentFile(MobileVideoSource source) => _player.open(
        Media(source.url.toString(),
            start: source.engineStart, httpHeaders: widget.api.mediaHeaders),
        play: !_background,
      );

  Future<void> _retrySameOriginalInSoftware() async {
    final source = _source;
    final native = _player.platform;
    bool current() =>
        mounted &&
        !_leaving &&
        !_background &&
        identical(source, _source) &&
        _eligibleForStartupRecovery;
    if (source == null ||
        native is! NativePlayer ||
        !current() ||
        !_startupRecovery.pending) {
      _startupRecovery.cancelPending();
      return;
    }
    try {
      await _openingFile?.catchError((Object _) {});
      if (!current() || !_startupRecovery.pending) return;
      final decodedWidth = int.tryParse((await native.getProperty(
            'video-out-params/w',
            waitForInitialization: false,
          ))
              .trim()) ??
          0;
      if (!current() || !_startupRecovery.pending) return;
      if (decodedWidth > 0) {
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
      if (!current() || !_startupRecovery.takeRetry()) return;
      if (configured.isEmpty || configured == 'no') {
        _recoveryFailed();
        return;
      }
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
        reopen: (same) {
          _openingSoftware = true;
          return _openCurrentFile(same);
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
      _error = '原片重试后仍未起播。可换一个片源版本，或试用原画优先。';
    });
  }

  Duration get _position {
    final position = _player.state.position;
    // The engine may initially report zero while the resume seek is loading.
    if (_player.state.duration <= Duration.zero && position == Duration.zero) {
      return _source?.resume ?? Duration.zero;
    }
    return _source?.reportPosition(position) ?? position;
  }

  Future<void> _open() async {
    try {
      final audio = await MobileAudioCapabilities.probe(_player);
      if (!mounted || _leaving) return;
      final source = widget.hdr10Trial
          ? await negotiateMobileHdr10Trial(widget.api, widget.item,
              audio: audio)
          : await negotiateMobileSource(
              widget.api,
              widget.item,
              mode: widget.sourceMode,
              audio: audio,
            );
      if (!mounted || _leaving) return;
      _source = source;
      final plan = source.plan;
      final native = _player.platform;
      if (widget.highBitrateCache && native is NativePlayer) {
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
      if (native is NativePlayer &&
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
      if (_eligibleForStartupRecovery) _startupClock.start();
      _openingFile = _openCurrentFile(source);
      await _openingFile;
      if (!mounted || _leaving) return;
      setState(() => _opened = true);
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
          _report.progress(position: _position, paused: !_player.state.playing);
        }
      });
    } on JellyfinApiException catch (e) {
      if (mounted && !_leaving) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && !_leaving) {
        setState(() => _error = '无法打开当前片源，请确认服务器连接和播放策略。');
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _background = true;
      if (_waitingForConnection) _clearConnectionWait();
      _retryDelay?.cancel();
      if (_startupRecovery.pending && mounted) {
        setState(_startupRecovery.cancelPending);
      }
      unawaited(_player.pause());
    }
  }

  Future<void> _finish() {
    final previous = _exitReport;
    if (previous != null) return previous;
    _heartbeat?.cancel();
    _networkWaitDeadline?.cancel();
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_errors.cancel());
    unawaited(_decoderLogs.cancel());
    unawaited(_networkBuffering.cancel());
    unawaited(_networkCompleted.cancel());
    unawaited(_networkPosition.cancel());
    unawaited(_decodedFrames.cancel());
    unawaited(_playing.cancel());
    unawaited(_finish());
    _secondary?.dispose();
    unawaited(_player.dispose());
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
    final platform = _player.platform;
    bool current() =>
        _canUseTools && _originalTimeline && identical(media, _plan);
    if (!current() || platform is! NativePlayer) return const [];
    return VideoChapter.read(
      (key) => platform.getProperty(key, waitForInitialization: false),
      duration: _player.state.duration,
      isCurrent: current,
    );
  }

  Future<Map<String, String>> _readDiagnostics() async {
    final state = _player.state;
    final video = state.videoParams;
    final engine = _player.platform;
    const unknown = '未报告';
    Future<String?> property(String key) async {
      if (!_canUseTools || engine is! NativePlayer) return null;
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
    final hdr = MobileHdrDiagnostics.read(plan: plan, property: property);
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
      if (_source case final source? when source.deliveryReasons.isNotEmpty)
        '服务器请求的原因': source.deliveryReasons.join(' · '),
      '内核解码尺寸': w != null && w > 0 && h != null && h > 0 ? '$w × $h' : unknown,
      '视频编码': state.track.video.codec?.toUpperCase() ?? unknown,
      ...audioReadback.rows,
      '当前硬解': properties[0] == 'no' ? '未使用' : properties[0] ?? unknown,
      '当前渲染器': properties[1] ?? unknown,
      ...colour.rows,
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

  Future<MobilePlaybackSmoothness?> _readSmoothness() async {
    final plan = _plan;
    final native = _player.platform;
    if (!_canUseTools || plan == null || native is! NativePlayer) return null;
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
    final native = _player.platform;
    if (!_canUseTools || plan == null || native is! NativePlayer) return false;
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

  Future<void> _chooseEpisode(BuildContext surface) async {
    final id = widget.item.seriesId;
    if (!_canUseTools || id == null || id.isEmpty) return;
    final fullscreen = isFullscreen(surface);
    final next = await showMobileEpisodes(
      surface,
      episodes: widget.api.fetchSeriesEpisodes(id),
      activeId: widget.item.id,
    );
    if (next == null || !_canUseTools || next.id == widget.item.id) return;
    if (fullscreen && surface.mounted) await exitFullscreen(surface);
    if (!_canUseTools) return;
    final settled = _leave();
    await settled.timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(MobilePlaybackExitResult(settled, next: next));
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
            .where((subtitle) =>
                RegExp(r'\.(srt|ass|ssa|vtt|webvtt)$', caseSensitive: false)
                    .hasMatch(subtitle.uri.path))
            .toList() ??
        const [];
  }

  Widget _optionsButton() => MobileVideoOptionsButton(
        readRate: () => _player.state.rate,
        setRate: (rate) async {
          if (_canUseTools) await _player.setRate(rate);
        },
        readChapters: _readChapters,
        readDiagnostics: _readDiagnostics,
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
          if (mounted && !_leaving) await _player.setAudioTrack(track);
        },
        selectSubtitle: _subtitles.useEmbedded,
        secondary: _originalTimeline ? _secondary : null,
        serverSubtitles: _externalSubtitles,
        activeServerSubtitle: () => _subtitles.external,
        selectServerSubtitle: (subtitle) =>
            _subtitles.useServer(subtitle, widget.api.downloadSubtitle),
      );

  @override
  Widget build(BuildContext context) => MobilePlaybackExit(
        finish: _leave,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                controller: _video,
                fit: BoxFit.contain,
                subtitleViewConfiguration:
                    const SubtitleViewConfiguration(visible: false),
                controls: (_) => Builder(
                  builder: (surface) => MobileVideoChrome(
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
                    fullscreen: isFullscreen(surface),
                    back: () {
                      if (isFullscreen(surface)) {
                        unawaited(exitFullscreen(surface));
                      } else {
                        unawaited(Navigator.of(surface).maybePop());
                      }
                    },
                    toggleFullscreen: () =>
                        unawaited(toggleFullscreen(surface)),
                    activeSegment: _activeSegment,
                    secondaryText: _secondary?.text,
                    loadPreview: _originalTimeline ? _loadTrickplay : null,
                    tools: [
                      if (!widget.hdr10Trial &&
                          widget.item.seriesId?.isNotEmpty == true)
                        IconButton(
                          tooltip: '选集',
                          icon: const Icon(Icons.playlist_play_rounded),
                          onPressed: () => unawaited(_chooseEpisode(surface)),
                        ),
                      _trackButton(MobileTrackKind.audio),
                      _trackButton(MobileTrackKind.subtitle),
                      _optionsButton(),
                    ],
                  ),
                ),
              ),
              if ((!_opened || _retrying || _startupRecovery.pending) &&
                  _error == null)
                IgnorePointer(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        if (_retrying || _startupRecovery.pending) ...[
                          const SizedBox(height: 12),
                          const Text('正在恢复播放…'),
                        ],
                      ],
                    ),
                  ),
                ),
              if (_waitingForConnection &&
                  _player.state.buffering &&
                  _error == null)
                IgnorePointer(
                  child: Center(
                    child: Chip(
                      avatar: const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      label: Text(
                          _connectionTakingLong ? '网络仍未恢复，可返回重开' : '连接恢复中…'),
                    ),
                  ),
                ),
              if (_error case final error?)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      margin: const EdgeInsets.all(24),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(error, textAlign: TextAlign.center),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

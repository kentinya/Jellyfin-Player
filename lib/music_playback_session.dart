import 'dart:async';

import 'jellyfin_api.dart';
import 'music_lyrics.dart';
import 'playback_reporter.dart';
import 'queue_controller.dart';

/// The application owns this engine, not the individual catalog or mini-player route.
abstract interface class MusicPlaybackEngine {
  Duration get position;
  bool get playing;
  Future<void> prepare();
  Future<void> open(
    Uri uri, {
    required Map<String, String> headers,
    Duration? start,
  });
  Future<void> stop();
}

class MusicPlaybackSession {
  MusicPlaybackSession({
    required this.engine,
    this.configureDecoder,
    required void Function() onChange,
    Future<List<PlaybackPlan>> Function(JellyfinApi, JellyfinItem, Duration)?
        negotiate,
    Timer Function(Future<void> Function()) scheduleHeartbeat =
        PlaybackReporter.heartbeat,
  })  : _onChange = onChange,
        _negotiate = negotiate ?? _defaultNegotiation,
        _scheduleHeartbeat = scheduleHeartbeat;

  final MusicPlaybackEngine engine;
  final Future<void> Function(List<MediaTrackInfo> originalTracks)?
      configureDecoder;
  final void Function() _onChange;
  final Future<List<PlaybackPlan>> Function(JellyfinApi, JellyfinItem, Duration)
      _negotiate;
  final Timer Function(Future<void> Function()) _scheduleHeartbeat;

  static Future<List<PlaybackPlan>> _defaultNegotiation(
    JellyfinApi api,
    JellyfinItem item,
    Duration startAt,
  ) =>
      api.negotiateSources(item, startAt: startAt);
  JellyfinApi? _api;
  JellyfinApi? _currentApi;
  _MusicStream? _stream;
  List<JellyfinItem> _queue = const [];
  MusicQueueController? _controller;
  JellyfinItem? _current;
  bool _loading = false;
  bool _disposed = false;
  String? _error;
  int _generation = 0;
  int _lastStop = 0;
  Timer? _heartbeat;
  Future<void> _tail = Future.value();

  List<JellyfinItem> get queue => _queue;
  MusicQueueController? get controller => _controller;
  JellyfinItem? get current => _current;
  bool get loading => _loading;
  String? get error => _error;
  Duration get streamOffset => _stream?.offset ?? Duration.zero;
  Duration get position => _stream?.position(engine.position) ?? Duration.zero;

  JellyfinApi? get currentApi => _currentApi;

  Future<List<MusicLyricLine>> fetchLyrics(JellyfinItem track) {
    final api = _currentApi;
    return api == null || track.id != _current?.id
        ? Future.value(const [])
        : api.fetchMusicLyrics(track.id);
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  void _notify() {
    if (!_disposed) _onChange();
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> start(
    JellyfinApi api,
    JellyfinItem item,
    List<JellyfinItem> items,
  ) {
    if (_disposed) return Future.value();
    final tracks = items.where((entry) => entry.isAudio).toList();
    if (!tracks.any((entry) => entry.id == item.id)) tracks.insert(0, item);
    _api = api;
    _queue = List.unmodifiable(tracks);
    _controller = MusicQueueController(
      length: tracks.length,
      index: tracks.indexWhere((entry) => entry.id == item.id),
    );
    return _open(item);
  }

  Future<void> _retire() async {
    final previous = _stream;
    _stream = null;
    if (previous == null) return;
    final lastPosition = previous.position(engine.position);
    final pendingStart = previous.startRequest;
    if (pendingStart != null) {
      // A heartbeat can have a start report outstanding independently of the
      // engine queue. Give it a brief chance to settle before sending stop.
      try {
        await pendingStart.timeout(const Duration(seconds: 1));
      } on TimeoutException {/* Stop is still best effort. */}
    }
    if (previous.started || pendingStart != null) {
      await previous.reporter.stop(
        previous.plan,
        position: lastPosition,
        deadline: const Duration(seconds: 3),
      );
    }
  }

  Future<void> _open(JellyfinItem item, {bool restart = false}) async {
    final api = _api;
    if (_disposed || api == null) return;
    final generation = ++_generation;
    _loading = true;
    _error = null;
    if (_current == null) {
      _current = item;
      _currentApi = api;
    }
    _notify();
    try {
      final latest = restart ? item : await api.refreshPlaybackItem(item);
      if (!_isCurrent(generation)) return;
      final startAt = restart ? Duration.zero : latest.resumeAt;
      final sources = await _negotiate(api, latest, startAt);
      if (!_isCurrent(generation)) return;
      if (sources.isEmpty) throw StateError('没有可播放的音频源');
      final plan = sources.first;
      final headers = api.mediaHeaders;
      Future<void>? publication;
      await _enqueue(() async {
        if (!_isCurrent(generation)) return;
        await engine.prepare();
        if (!_isCurrent(generation)) return;
        await _retire();
        // The transition now owns the engine. A newer lookup cannot leave the
        // old stream active but unreported; an explicit stop still fences it.
        if (_disposed || generation <= _lastStop) return;
        var transcode = plan.transcodeFirst;
        final configure = configureDecoder;
        try {
          if (configure != null) {
            await configure(transcode ? const [] : plan.tracks);
          }
          await engine.open(
            plan.preferredUrl,
            headers: headers,
            start: !transcode && startAt > Duration.zero ? startAt : null,
          );
        } catch (_) {
          if (!_isCurrent(generation)) return;
          if (!plan.canFallback || plan.transcodeUrl == null) rethrow;
          transcode = true;
          if (configure != null) await configure(const []);
          await engine.open(plan.transcodeUrl!, headers: headers);
        }
        // Let an already-started native open settle before touching the engine
        // again. If newer discovery fails, keep this real stream reportable.
        // A stop request, unlike discovery, always invalidates the open.
        if (_disposed || generation <= _lastStop) return;
        _current = item;
        _currentApi = api;
        final stream = _MusicStream(
          reporter: PlaybackReporter(api),
          plan: plan,
          method: transcode ? 'Transcode' : plan.playMethod,
          offset: transcode ? startAt : Duration.zero,
        );
        _stream = stream;
        _heartbeat ??= _scheduleHeartbeat(_progress);
        if (_isCurrent(generation)) {
          _loading = false;
          _notify();
        }
        // A slow Jellyfin report must not keep the real track or controls stale.
        publication = _reportStart(
          stream,
          startAt > Duration.zero ? startAt : position,
        );
      });
      await publication;
    } catch (e) {
      if (_isCurrent(generation)) _error = '$e';
    } finally {
      if (_isCurrent(generation)) {
        _loading = false;
        _notify();
      }
    }
  }

  Future<void> _reportStart(_MusicStream stream, Duration position) {
    return stream.startRequest ??= () async {
      try {
        await stream.reporter.start(
          stream.plan,
          position: position,
          playMethod: stream.method,
        );
        stream.started = true;
      } catch (_) {
        // Don't interrupt music: the heartbeat can retry the start report.
      } finally {
        stream.startRequest = null;
      }
    }();
  }

  Future<void> _progress() async {
    final stream = _stream;
    if (_disposed || _loading || stream == null || stream.reporting) return;
    stream.reporting = true;
    try {
      if (!stream.started) {
        await _reportStart(stream, position);
        if (!identical(_stream, stream) ||
            !stream.started ||
            _loading ||
            _disposed) {
          return;
        }
      }
      await stream.reporter.progress(
        stream.plan,
        position: position,
        paused: !engine.playing,
        playMethod: stream.method,
      );
    } catch (_) {
      // Temporary server failures don't stop local playback.
    } finally {
      stream.reporting = false;
    }
  }

  Future<void> next({bool completed = false}) async {
    if (_disposed || (completed && _loading)) return;
    final controller = _controller;
    final index = controller?.next(completed: completed);
    if (index != null) {
      await _open(
        _queue[index],
        restart: completed && controller?.repeat == RepeatMode.one,
      );
    }
  }

  Future<void> previous() async {
    if (_disposed) return;
    final index = _controller?.previous();
    if (index != null) await _open(_queue[index]);
  }

  Future<void> select(int index) async {
    if (_disposed || index < 0 || index >= _queue.length) return;
    _controller?.select(index);
    await _open(_queue[index]);
  }

  void toggleShuffle() {
    final controller = _controller;
    if (controller == null) return;
    controller.shuffle = !controller.shuffle;
    _notify();
  }

  void cycleRepeat() {
    final controller = _controller;
    if (controller == null) return;
    controller.repeat = RepeatMode
        .values[(controller.repeat.index + 1) % RepeatMode.values.length];
    _notify();
  }

  void engineError(String error) {
    if (_disposed || _loading || _current == null) return;
    _error = error;
    _notify();
  }

  Future<void> stop() {
    if (_disposed) return Future.value();
    _lastStop = ++_generation;
    _heartbeat?.cancel();
    _heartbeat = null;
    _current = null;
    _currentApi = null;
    _queue = const [];
    _controller = null;
    _api = null;
    _error = null;
    _loading = false;
    final pendingStop = _enqueue(() async {
      await _retire();
      await engine.stop();
    });
    _notify();
    return pendingStop;
  }

  Future<void> dispose() {
    if (_disposed) return _tail;
    final stopping = stop();
    _disposed = true;
    return stopping;
  }
}

class _MusicStream {
  _MusicStream({
    required this.reporter,
    required this.plan,
    required this.method,
    required this.offset,
  });

  final PlaybackReporter reporter;
  final PlaybackPlan plan;
  final String method;
  final Duration offset;
  Future<void>? startRequest;
  bool started = false;
  bool reporting = false;

  Duration position(Duration enginePosition) => offset + enginePosition;
}

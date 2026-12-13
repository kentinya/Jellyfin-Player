import 'dart:async';

import 'jellyfin_api.dart';
import 'video_delivery.dart';

typedef OpenVideo = Future<void> Function({Duration? resumeOverride});
typedef StopVideoReport = Future<void> Function(
  PlaybackPlan plan,
  Duration position,
);

/// Coordinates video selections independently of Flutter and the renderer.
/// Network results are last-request-wins; native opens are serialized.
class VideoPlaybackSession {
  VideoPlaybackSession({
    required JellyfinItem initialItem,
    required Future<JellyfinItem> Function(JellyfinItem) refresh,
    required Future<List<PlaybackPlan>> Function(JellyfinItem) negotiate,
    required Duration Function() readPosition,
    this.directPlayOnly = false,
  })  : _item = initialItem,
        _refresh = refresh,
        _negotiate = negotiate,
        _readPosition = readPosition;

  final Future<JellyfinItem> Function(JellyfinItem) _refresh;
  final Future<List<PlaybackPlan>> Function(JellyfinItem) _negotiate;
  final Duration Function() _readPosition;
  final bool directPlayOnly;

  bool _permitted(PlaybackPlan plan) =>
      !directPlayOnly || (plan.supportsDirectPlay && plan.directUrl != null);

  JellyfinItem _item;
  PlaybackPlan? _plan;
  List<PlaybackPlan> _sources = const [];
  String? _manualSourceId;
  bool _fresh = true;
  bool _restart = false;
  bool _usingTranscode = false;
  bool _opening = false;
  Duration _pendingResume = Duration.zero;
  Duration _offset = Duration.zero;
  int _generation = 0;
  bool _closed = false;
  Future<void> _tail = Future.value();
  Future<void>? _closeResult;

  JellyfinItem get item => _item;
  PlaybackPlan? get plan => _plan;
  List<PlaybackPlan> get sources => _sources;
  bool get closed => _closed;
  bool get usingTranscode => _usingTranscode;
  Duration get offset => _offset;

  bool _current(int generation) => !_closed && generation == _generation;

  Future<void> _serialize(Future<void> Function() work) {
    final next = _tail.then((_) => work());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  PlaybackPlan _chooseSource(JellyfinItem item, List<PlaybackPlan> sources) {
    final manual = item.id == _item.id ? _manualSourceId : null;
    if (manual != null) {
      for (final source in sources) {
        if (source.mediaSourceId == manual) return source;
      }
      throw StateError('手动选择的媒体版本已不可用。请退出播放后重新打开，由播放器重新选源。');
    }
    if (item.isAudio) return sources.first;

    // Keep Jellyfin's order among equivalent paths. Do not assume that high
    // bitrate, larger resolution or the presence of HDR means a better edition.
    var best = sources.first;
    var rank = _qualityRank(best);
    for (final source in sources.skip(1)) {
      if (rank == 0) break;
      final candidateRank = _qualityRank(source);
      if (candidateRank < rank) {
        best = source;
        rank = candidateRank;
      }
    }
    return best;
  }

  static int _qualityRank(PlaybackPlan plan) =>
      switch (plan.videoDelivery(serverPath: plan.transcodeFirst)) {
        VideoDelivery.directPlay => 0,
        VideoDelivery.directStream || VideoDelivery.remux => 1,
        VideoDelivery.audioTranscode => 2,
        VideoDelivery.unknownTranscode => 3,
        VideoDelivery.videoTranscode => 4,
      };

  Future<void> start({
    required Future<void> Function() configure,
    required OpenVideo open,
  }) =>
      _load(
        resolve: () async => _item,
        refresh: _fresh,
        beforeSelect: configure,
        open: open,
        switching: false,
      );

  Future<void> switchItem(
    Future<JellyfinItem?> Function() resolve, {
    bool restart = false,
    required Future<void> Function() prepareEngine,
    required StopVideoReport stopPrevious,
    required void Function() didSelect,
    required OpenVideo open,
  }) =>
      _load(
        resolve: resolve,
        refresh: !restart,
        beforeSelect: prepareEngine,
        stopPrevious: stopPrevious,
        didSelect: didSelect,
        open: open,
        switching: true,
        restart: restart,
      );

  Future<void> _load({
    required Future<JellyfinItem?> Function() resolve,
    required bool refresh,
    required Future<void> Function() beforeSelect,
    StopVideoReport? stopPrevious,
    void Function()? didSelect,
    required OpenVideo open,
    required bool switching,
    bool restart = false,
  }) async {
    if (_closed) return;
    final generation = ++_generation;
    try {
      final target = await resolve();
      if (!_current(generation) || target == null) return;
      final next = refresh ? await _refresh(target) : target;
      if (!_current(generation)) return;
      final options = (await _negotiate(next)).where(_permitted).toList();
      if (!_current(generation)) return;
      if (options.isEmpty) {
        throw StateError(directPlayOnly ? '强制原画：当前没有可直放的版本' : '没有可播放的媒体源');
      }
      await _serialize(() async {
        if (!_current(generation)) return;
        await beforeSelect();
        if (!_current(generation)) return;
        final selected = _chooseSource(next, options);
        final old = _plan;
        if (old != null && stopPrevious != null) {
          await stopPrevious(old, position());
        }
        if (!_current(generation)) return;
        if (next.id != _item.id) _manualSourceId = null;
        _item = next;
        _sources = List.unmodifiable(options);
        _plan = selected;
        if (switching) {
          _fresh = true;
          _restart = restart;
          _offset = Duration.zero;
          _pendingResume = Duration.zero;
          _usingTranscode = false;
        }
        didSelect?.call();
        // Once a native open begins, let it finish or see the close fence.
        // The next open cannot touch the engine until this one has returned.
        await open();
      });
    } catch (_) {
      if (_current(generation)) rethrow;
    }
  }

  Future<void> switchSource(
    PlaybackPlan choice, {
    required StopVideoReport stopPrevious,
    required void Function() didSelect,
    required OpenVideo open,
  }) {
    if (_closed ||
        !_sources.contains(choice) ||
        choice.mediaSourceId == _plan?.mediaSourceId) {
      return Future.value();
    }
    final generation = ++_generation;
    return _serialize(() async {
      if (!_current(generation) || !_sources.contains(choice)) return;
      final old = _plan;
      if (old == null || old.mediaSourceId == choice.mediaSourceId) return;
      final resume = position();
      await stopPrevious(old, resume);
      if (!_current(generation)) return;
      _plan = choice;
      _manualSourceId = choice.mediaSourceId;
      didSelect();
      await open(resumeOverride: resume);
    });
  }

  Future<void> recover(Future<void> Function() repair) {
    final failedPlan = _plan;
    final generation = _generation;
    return _serialize(() async {
      if (_current(generation) && identical(_plan, failedPlan)) await repair();
    });
  }

  /// Native fallback can refresh the session/URL without changing the edition.
  bool replacePlan(PlaybackPlan expected, PlaybackPlan replacement) {
    if (_closed || !identical(_plan, expected) || !_permitted(replacement)) {
      return false;
    }
    _plan = replacement;
    return true;
  }

  VideoOpenAttempt? beginOpen({
    required bool forceTranscode,
    Duration? resumeOverride,
  }) {
    final plan = _plan;
    if (_closed || plan == null) return null;
    if (directPlayOnly && (forceTranscode || !_permitted(plan))) {
      throw StateError('强制原画禁止服务器转码');
    }
    final url = forceTranscode ? plan.transcodeUrl : plan.preferredUrl;
    if (url == null) throw StateError('当前没有可用转码地址');
    final requested = resumeOverride ??
        (_restart
            ? Duration.zero
            : _fresh
                ? _item.resumeAt
                : position());
    final resume = requested < Duration.zero ? Duration.zero : requested;
    _pendingResume = resume;
    _opening = true;
    _usingTranscode = forceTranscode || plan.transcodeFirst;
    final hls = plan.transcodeProtocol?.toLowerCase() == 'hls' ||
        url.path.toLowerCase().endsWith('.m3u8');
    final serverSeeks = _usingTranscode && !hls;
    _offset = serverSeeks ? resume : Duration.zero;
    final target = _usingTranscode ? _withServerStart(url, _offset) : url;
    return VideoOpenAttempt(
      plan: plan,
      target: target,
      resume: resume,
      engineStart: serverSeeks ? Duration.zero : resume,
    );
  }

  // Jellyfin HLS playlists are on the full media timeline. An old start
  // parameter must not cut the playlist or be forwarded to a segment URL.
  // Progressive transcodes instead receive the absolute start on the URL.
  Uri _withServerStart(Uri url, Duration start) {
    final params = Map<String, List<String>>.of(url.queryParametersAll);
    final oldKeys = params.keys
        .where((key) => key.toLowerCase() == 'starttimeticks')
        .toList();
    if (oldKeys.isEmpty && start == Duration.zero) return url;
    if (oldKeys.length == 1 &&
        start > Duration.zero &&
        params[oldKeys.single]!.length == 1 &&
        params[oldKeys.single]!.single ==
            '${JellyfinApi.durationTicks(start)}') {
      return url;
    }
    for (final key in oldKeys) {
      params.remove(key);
    }
    if (start > Duration.zero) {
      params['StartTimeTicks'] = ['${JellyfinApi.durationTicks(start)}'];
    }
    return url.replace(queryParameters: params);
  }

  void markOpened() {
    _opening = false;
    _fresh = false;
    _restart = false;
  }

  Duration position() {
    if (_opening) return _pendingResume;
    final current = _readPosition();
    if (_usingTranscode) return _offset + current;
    if (_pendingResume > Duration.zero && current == Duration.zero) {
      return _pendingResume;
    }
    if (current > Duration.zero) _pendingResume = Duration.zero;
    return current;
  }

  Future<void> close(Future<void> Function() saveAndStop) {
    final existing = _closeResult;
    if (existing != null) return existing;
    _closed = true;
    ++_generation;
    final result = Completer<void>();
    _closeResult = result.future;
    unawaited(Future<void>.sync(saveAndStop).then(
      (_) => result.complete(),
      onError: (Object error, StackTrace stack) =>
          result.completeError(error, stack),
    ));
    return result.future;
  }
}

class VideoOpenAttempt {
  const VideoOpenAttempt({
    required this.plan,
    required this.target,
    required this.resume,
    required this.engineStart,
  });
  final PlaybackPlan plan;
  final Uri target;
  final Duration resume;
  final Duration engineStart;
}

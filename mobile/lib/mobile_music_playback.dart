import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/music_playback_session.dart';
import 'package:jellyfin_universal_player/queue_controller.dart';

import 'mobile_lan_http.dart';
import 'mobile_music_engine.dart';
import 'mobile_music_system.dart';

/// One music player and queue per app, independent of the catalog routes.
/// Focus interruptions preserve play intent; user and device stops cancel it.
class MobileMusicPlayback extends ChangeNotifier with WidgetsBindingObserver {
  MobileMusicPlayback({
    required this.api,
    MobileMusicEngine? engine,
    MobileMusicSystem? system,
  })  : _engine = engine ??
            NativeMobileMusicEngine(
              resolve: (uri) => MobileLanMedia.resolve(api, uri, image: false),
            ),
        _system = system ??
            (!kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android &&
                    engine == null
                ? AndroidMobileMusicSystem.shared
                : null) {
    WidgetsBinding.instance.addObserver(this);
    _subscriptions.addAll([
      _engine.completed.listen(_completed),
      _engine.errors.listen((_) => session.engineError('无法播放这首歌')),
      _engine.changes.listen((_) => _changed()),
      if (_system != null)
        _system.commands
            .where((command) => command.owner == _owner)
            .listen((command) => _receive(command.action)),
    ]);
  }

  final JellyfinApi api;
  final MobileMusicEngine _engine;
  final MobileMusicSystem? _system;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  late final session = MusicPlaybackSession(
    engine: _engine,
    onChange: () => _changed(force: true),
  );
  int _owner = _nextOwner++;
  static int _nextOwner = DateTime.now().microsecondsSinceEpoch;
  final _publishClock = Stopwatch()..start();
  bool _background = false, _backgroundReady = false, _systemAcquired = false;
  bool _wantsMusic = false, _starting = false, _disposed = false;
  bool _focusInterrupted = false, _foregroundSuspended = false;
  bool _videoActive = false, _ownerRequested = false;
  int _intent = 0, _publishedAt = -1000;
  Object? _publishedKey;

  bool get videoActive => _videoActive;
  bool get playing =>
      _engine.playing && _wantsMusic && !_blocked && !_videoActive;
  bool get playRequested => _wantsMusic;
  Duration get duration => _engine.duration;

  void _changed({bool force = false}) {
    if (_disposed) return;
    _publish(force: force);
    notifyListeners();
  }

  bool get _blocked => _focusInterrupted || (_background && !_backgroundReady);

  Future<void> start(JellyfinItem item, List<JellyfinItem> queue) =>
      _startPlaying(() => session.start(api, item, queue));

  Future<void> next() => _startPlaying(() => session.next());

  Future<void> previous() => _startPlaying(session.previous);

  Future<void> select(int index) => _startPlaying(() => session.select(index));

  Future<void> toggle() =>
      _wantsMusic ? _pause() : _startPlaying(() => _resume(retry: true));

  Future<void> seek(Duration position) {
    final local = position - session.streamOffset;
    final length = _engine.duration;
    if (length <= Duration.zero) return Future.value();
    return _engine.seek(local < Duration.zero
        ? Duration.zero
        : local > length
            ? length
            : local);
  }

  Future<void> _startPlaying(Future<void> Function() play) async {
    if (_disposed || _videoActive || _blocked) return;
    final generation = ++_intent;
    final owner = _owner;
    _starting = true;
    try {
      _ownerRequested = _system != null;
      final access =
          await _system?.acquire(owner) ?? MobileMusicAccess.foreground;
      if (_disposed || owner != _owner) {
        await _system?.release(owner);
        return;
      }
      if (generation != _intent || _videoActive) {
        if (!_wantsMusic && !_starting) await _system?.release(owner);
        return;
      }
      _systemAcquired = access != MobileMusicAccess.denied && _system != null;
      _backgroundReady = access == MobileMusicAccess.background;
      if (access == MobileMusicAccess.denied) {
        throw StateError('Android audio focus is not available');
      }
      _wantsMusic = true;
      if (_blocked) {
        // The system can suspend focus or hide the app while acquire is pending.
        // Prepare the selected track paused, rather than starting audible playback.
        _foregroundSuspended = _background && !_backgroundReady;
        await _engine.pauseForBackground();
      } else {
        _engine.allowForeground();
      }
      if (generation != _intent || _disposed || _videoActive) return;
      _changed(force: true);
      await play();
    } finally {
      if (!_disposed && generation == _intent) {
        _starting = false;
        _changed(force: true);
      }
    }
  }

  Future<void> _pause() async {
    _intent++;
    _wantsMusic = false;
    _starting = false;
    _foregroundSuspended = false;
    _focusInterrupted = false;
    // Publishing first makes Android relinquish focus even if a decoder pause
    // is still queued; late focus callbacks must not restart this intent.
    _changed(force: true);
    await _engine.pauseForBackground();
    _changed(force: true);
  }

  Future<void> _resume({bool retry = false}) async {
    if (_disposed || !_wantsMusic || _videoActive || _blocked) return;
    final index = session.controller?.index;
    if (retry && session.error != null && index != null) {
      await session.select(index);
    } else if (session.current != null) {
      await _engine.setPlaying(true);
    }
  }

  void _run(Future<void> Function() work) {
    unawaited(Future<void>.sync(work).catchError((Object _) {}));
  }

  void _completed(bool value) {
    if (!value || !_wantsMusic || _blocked || _videoActive || session.loading) {
      return;
    }
    final queue = session.controller;
    if (queue?.canGoNext != true && queue?.repeat != RepeatMode.one) {
      _run(_pause);
    } else {
      _run(() => _startPlaying(() => session.next(completed: true)));
    }
  }

  void _receive(MobileMusicAction action) {
    if (_disposed || _videoActive) return;
    switch (action) {
      case MobileMusicAction.focusTransientLoss:
        _focusInterrupted = true;
        if (_wantsMusic || _starting) {
          _changed(force: true);
          _run(_engine.pauseForBackground);
        }
      case MobileMusicAction.focusGain:
        if (!_focusInterrupted) return;
        _focusInterrupted = false;
        if (_wantsMusic && !_blocked) {
          _engine.allowForeground();
          _run(_resume);
        }
      // The resume command may still be queued. Its engine event will publish
      // the final state; do not emit a paused/idle snapshot and abandon focus.
      case MobileMusicAction.focusLoss:
        _focusInterrupted = false;
        _run(_pause);
      case MobileMusicAction.serviceStopped:
        _backgroundReady = false;
        _systemAcquired = false;
        _focusInterrupted = false;
        _run(_pause);
      case MobileMusicAction.pause:
        _run(_pause);
      case MobileMusicAction.stop:
        _run(reset);
      case MobileMusicAction.play:
        if (!_wantsMusic && session.current != null && !session.loading) {
          _run(() => _startPlaying(() => _resume(retry: true)));
        }
      case MobileMusicAction.next:
        if (session.controller?.canGoNext == true && !session.loading) {
          _run(next);
        }
      case MobileMusicAction.previous:
        if (session.controller?.canGoPrevious == true && !session.loading) {
          _run(previous);
        }
    }
  }

  void _publish({required bool force}) {
    final system = _system;
    if (!_systemAcquired || system == null) return;
    final item = session.current;
    final queue = session.controller;
    final loading = !playing && (session.loading || _starting) && _wantsMusic;
    final previous = !loading && queue?.canGoPrevious == true;
    final next = !loading && queue?.canGoNext == true;
    final focusResumePending =
        _wantsMusic && (_focusInterrupted || _foregroundSuspended);
    final engine = _engine;
    final networkStream = engine is MusicNetworkStream &&
        (engine as MusicNetworkStream).networkStream;
    final key = (
      item?.id,
      playing,
      loading,
      previous,
      next,
      duration,
      focusResumePending,
      networkStream
    );
    final now = _publishClock.elapsedMilliseconds;
    if (!force && key == _publishedKey && now - _publishedAt < 900) return;
    _publishedKey = key;
    _publishedAt = now;
    unawaited(system.publish(
      _owner,
      MobileMusicSnapshot(
        title: item?.name,
        artist: item?.artist ?? item?.album,
        duration: duration + session.streamOffset,
        position: session.position,
        playing: playing,
        loading: loading,
        hasTrack: item != null,
        previous: previous,
        next: next,
        focusResumePending: focusResumePending,
        networkStream: networkStream,
      ),
    ));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _background = true;
      if (!_backgroundReady && _wantsMusic && !_foregroundSuspended) {
        _foregroundSuspended = true;
        _changed(force: true);
        _run(_engine.pauseForBackground);
      }
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      if (_foregroundSuspended) {
        _foregroundSuspended = false;
        if (_wantsMusic && !_focusInterrupted && !_videoActive) {
          _run(() => _startPlaying(_resume));
        }
      }
    }
  }

  Future<void> beginVideo() async {
    _videoActive = true;
    _focusInterrupted = false;
    await _pause();
    _systemAcquired = false;
    _backgroundReady = false;
    // Rotate the service owner before releasing it so queued commands from
    // the previous audio session cannot affect the player after video.
    final previous = _owner;
    _owner = _nextOwner++;
    final requested = _ownerRequested;
    _ownerRequested = false;
    if (requested) await _system?.release(previous);
  }

  void endVideo() {
    _videoActive = false;
    _changed(force: true);
  }

  Future<void> reset() async {
    if (_disposed) return;
    final previous = _owner;
    _owner = _nextOwner++;
    final requested = _ownerRequested;
    _ownerRequested = false;
    _systemAcquired = false;
    _backgroundReady = false;
    _focusInterrupted = false;
    _videoActive = false;
    final pausing = _pause();
    final stopping = session.stop();
    await Future.wait([
      pausing,
      stopping,
      if (requested && _system != null) _system.release(previous),
    ]);
  }

  @override
  void dispose() {
    final stopping = reset();
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _run(() async {
      try {
        await stopping;
      } finally {
        try {
          await session.dispose();
        } finally {
          await _engine.dispose();
        }
      }
    });
    super.dispose();
  }
}

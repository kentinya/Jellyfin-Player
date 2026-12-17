import 'dart:async';

import 'package:media_kit/media_kit.dart';

import 'mobile_video_audio_focus.dart';

/// One stable single-video player for the page, controls and progress reporter.
/// The default mpv engine also owns the Flutter texture. An alternate engine
/// owns its native surface and may only be attached during playback startup.
/// Stream subscribers do not have to rebind when the startup route changes.
class MobilePlaybackSession extends PlatformPlayer {
  MobilePlaybackSession(this.primary, {this.videoAudioFocus})
      : _active = primary.platform!,
        super(configuration: const PlayerConfiguration()) {
    videoAudioFocus?.interrupt = _onAudioInterruption;
    _bind();
  }

  final Player primary;
  final MobileVideoAudioFocus? videoAudioFocus;
  bool _automaticPlayBlocked = false;

  void _onAudioInterruption() {
    if (_closed || usingAlternate) return;
    _automaticPlayBlocked = true;
    unawaited(pause().catchError((Object _) {}));
  }

  Future<bool> _allowPrimaryAudio(int intent) async {
    if (usingAlternate || videoAudioFocus == null) return true;
    final granted = await videoAudioFocus!.acquire();
    if (!_closed && intent == _intentRevision && !granted) {
      _automaticPlayBlocked = true;
      _intent(false);
    }
    return granted;
  }

  PlatformPlayer _active;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Future<void>? _closingAlternate;
  Future<void>? _closing;
  bool _closed = false;
  int _generation = 0, _openRevision = 0;
  bool _requestedPlaying = false;
  int _intentRevision = 0;
  bool get requestedPlaying => _requestedPlaying;

  void _intent(bool playing) {
    ++_intentRevision;
    _requestedPlaying = playing;
  }

  bool get usingAlternate => !identical(_active, primary.platform);
  NativePlayer? get native =>
      _active is NativePlayer ? _active as NativePlayer : null;

  @override
  PlayerState get state => _active.state;

  void attachAlternate(PlatformPlayer engine) {
    if (_closed ||
        usingAlternate ||
        _closingAlternate != null ||
        identical(engine, primary.platform)) {
      throw StateError('Cannot attach a second playback engine');
    }
    unawaited(videoAudioFocus?.release());
    _activate(engine);
  }

  /// Stops forwarding the old engine immediately, and closes it before the
  /// caller may open the fallback source. The primary is not rebuilt.
  Future<void> usePrimary() async {
    if (_closed) return;
    if (!usingAlternate) {
      await _closingAlternate;
      return;
    }
    final previous = _active;
    _activate(primary.platform!);
    final close = _closingAlternate = Future.sync(previous.dispose);
    try {
      await close;
    } finally {
      if (identical(close, _closingAlternate)) _closingAlternate = null;
    }
  }

  void _activate(PlatformPlayer next) {
    ++_generation;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _active = next;
    _bind();
    final s = next.state;
    playingController.add(s.playing);
    completedController.add(s.completed);
    bufferingController.add(s.buffering);
    positionController.add(s.position);
    durationController.add(s.duration);
    rateController.add(s.rate);
    videoParamsController.add(s.videoParams);
    audioParamsController.add(s.audioParams);
    trackController.add(s.track);
    tracksController.add(s.tracks);
    subtitleController.add(s.subtitle);
  }

  void _bind() {
    final generation = _generation;
    final s = _active.stream;
    void forward<T>(Stream<T> source, StreamController<T> target) {
      _subscriptions.add(source.listen((value) {
        if (!_closed && generation == _generation) target.add(value);
      }));
    }

    forward(s.playing, playingController);
    _subscriptions.add(s.completed.listen((completed) {
      if (_closed || generation != _generation) return;
      if (completed && !usingAlternate && videoAudioFocus != null) {
        _intent(false);
        unawaited(videoAudioFocus!.release());
      }
      completedController.add(completed);
    }));
    forward(s.buffering, bufferingController);
    forward(s.position, positionController);
    forward(s.duration, durationController);
    forward(s.rate, rateController);
    forward(s.videoParams, videoParamsController);
    forward(s.audioParams, audioParamsController);
    forward(s.track, trackController);
    forward(s.tracks, tracksController);
    forward(s.subtitle, subtitleController);
    forward(s.log, logController);
    forward(s.error, errorController);
  }

  /// One source contract for both engines. The Jellyfin timeline and selected
  /// delivery policy stay in the page, outside either decoder.
  Future<void> openSource({
    required Uri url,
    required Map<String, String> headers,
    required Duration start,
    required bool play,
    int? dolbyProfile,
    bool lanRelay = false,
  }) =>
      open(
        Media(url.toString(),
            start: start,
            extras: {
              if (dolbyProfile != null) 'dvProfile': dolbyProfile,
              if (lanRelay) 'lanRelay': true,
            },
            httpHeaders: headers),
        play: play,
      );

  Future<void> _call(Future<void> Function(PlatformPlayer) operation) async {
    if (_closed) return;
    final generation = _generation;
    final target = _active;
    if (_closingAlternate case final pending?) await pending;
    if (!_closed && generation == _generation) await operation(target);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) {
    _intent(play && !_automaticPlayBlocked);
    final intent = _intentRevision;
    final revision = ++_openRevision;
    final generation = _generation;
    bool sameSource() =>
        !_closed && generation == _generation && revision == _openRevision;
    return _call((engine) async {
      final needsFocus = !usingAlternate && videoAudioFocus != null;
      var shouldPlay = _requestedPlaying;
      if (needsFocus) {
        shouldPlay = shouldPlay && await _allowPrimaryAudio(intent);
      }
      if (!sameSource()) return;
      try {
        if (engine is NativePlayer &&
            playable is Media &&
            playable.extras?['lanRelay'] == true) {
          await _openNativeRelay(
            engine,
            playable,
            sameSource: sameSource,
            shouldPlay: () => shouldPlay && _requestedPlaying,
          );
        } else {
          await engine.open(playable, play: shouldPlay && _requestedPlaying);
        }
        // A late open must not unpause after Home, focus loss or route exit.
        if (sameSource() && intent != _intentRevision && !_requestedPlaying) {
          await engine.pause();
        }
      } catch (_) {
        if (sameSource() && intent == _intentRevision && needsFocus) {
          _intent(false);
          await videoAudioFocus!.release();
        }
        rethrow;
      } finally {
        if (sameSource() && !_requestedPlaying && needsFocus) {
          await videoAudioFocus!.release();
        }
      }
    });
  }

  Future<void> _openNativeRelay(
    NativePlayer engine,
    Media media, {
    required bool Function() sameSource,
    required bool Function() shouldPlay,
  }) async {
    final uri = Uri.parse(media.uri);
    if (uri.scheme != 'http' ||
        uri.host != '127.0.0.1' ||
        !uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^/media/[a-f0-9]{48}(\.[a-z0-9]+)?
    if (_automaticPlayBlocked) return Future.value();
    _intent(true);
    final intent = _intentRevision;
    final revision = _openRevision;
    final generation = _generation;
    return _call((engine) async {
      if (!usingAlternate &&
          videoAudioFocus != null &&
          !await _allowPrimaryAudio(intent)) {
        return;
      }
      if (_closed || intent != _intentRevision || generation != _generation) {
        return;
      }
      try {
        await engine.play();
        if (!_closed &&
            generation == _generation &&
            revision == _openRevision &&
            intent != _intentRevision &&
            !_requestedPlaying) {
          await engine.pause();
        }
      } catch (_) {
        if (!_closed &&
            generation == _generation &&
            intent == _intentRevision) {
          _intent(false);
          await videoAudioFocus?.release();
        }
        rethrow;
      }
    });
  }

  Future<void> playFromUser() {
    _automaticPlayBlocked = false;
    return play();
  }

  Future<void> pauseFromUser() {
    if (videoAudioFocus != null) _automaticPlayBlocked = true;
    return pause();
  }

  @override
  Future<void> pause() {
    _intent(false);
    final release = videoAudioFocus?.release();
    return _call((engine) => engine.pause()).whenComplete(() async {
      await release;
    });
  }

  @override
  Future<void> playOrPause() => state.playing ||
          (!state.completed &&
              requestedPlaying &&
              (state.buffering || (!usingAlternate && videoAudioFocus != null)))
      ? pauseFromUser()
      : playFromUser();

  @override
  Future<void> stop() {
    _intent(false);
    final release = videoAudioFocus?.release();
    return _call((engine) => engine.stop()).whenComplete(() async {
      await release;
    });
  }

  @override
  Future<void> seek(Duration duration) =>
      _call((engine) => engine.seek(duration));
  @override
  Future<void> setRate(double rate) => _call((engine) => engine.setRate(rate));
  @override
  Future<void> setAudioTrack(AudioTrack track) =>
      _call((engine) => engine.setAudioTrack(track));
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) =>
      _call((engine) => engine.setSubtitleTrack(track));

  @override
  Future<void> dispose() => _closing ??= _dispose(() => super.dispose());

  Future<void> _dispose(Future<void> Function() closeStreams) async {
    _closed = true;
    ++_generation;
    final disposeFocus = videoAudioFocus?.dispose();
    try {
      await Future.wait(
          _subscriptions.map((subscription) => subscription.cancel()));
      _subscriptions.clear();
      await _closingAlternate;
      if (usingAlternate) await _active.dispose();
    } finally {
      try {
        await primary.dispose();
      } finally {
        try {
          await disposeFocus;
        } finally {
          await closeStreams();
        }
      }
    }
  }
}
).hasMatch(uri.path) ||
        (media.httpHeaders?.isNotEmpty ?? false)) {
      throw StateError('Invalid protected loopback media');
    }
    // NativePlayer.open writes a temporary playlist and invokes loadlist,
    // which conflicts with mpv's protected reference policy. add uses
    // loadfile for the one approved URL, preserving Media (resume/headers)
    // for media_kit's on-load hooks. Never relax the demuxer's guards.
    await NativePlayer.lock.synchronized(() async {
      if (!sameSource()) return;
      await engine.stop(synchronized: false);
      if (!sameSource()) return;
      await engine.pause(synchronized: false);
      engine.current = <Media>[];
      await engine.add(media, synchronized: false);
      if (!sameSource()) return;
      if (await engine.getProperty('playlist-count') != '1') {
        throw StateError('Native player rejected the loopback media');
      }
      if (!sameSource()) return;
      await engine.setProperty('playlist-pos', '0');
      if (sameSource() && shouldPlay()) {
        await engine.play(synchronized: false);
      }
    });
  }

  @override
  Future<void> play() {
    if (_automaticPlayBlocked) return Future.value();
    _intent(true);
    final intent = _intentRevision;
    final revision = _openRevision;
    final generation = _generation;
    return _call((engine) async {
      if (!usingAlternate &&
          videoAudioFocus != null &&
          !await _allowPrimaryAudio(intent)) {
        return;
      }
      if (_closed || intent != _intentRevision || generation != _generation) {
        return;
      }
      try {
        await engine.play();
        if (!_closed &&
            generation == _generation &&
            revision == _openRevision &&
            intent != _intentRevision &&
            !_requestedPlaying) {
          await engine.pause();
        }
      } catch (_) {
        if (!_closed &&
            generation == _generation &&
            intent == _intentRevision) {
          _intent(false);
          await videoAudioFocus?.release();
        }
        rethrow;
      }
    });
  }

  Future<void> playFromUser() {
    _automaticPlayBlocked = false;
    return play();
  }

  Future<void> pauseFromUser() {
    if (videoAudioFocus != null) _automaticPlayBlocked = true;
    return pause();
  }

  @override
  Future<void> pause() {
    _intent(false);
    final release = videoAudioFocus?.release();
    return _call((engine) => engine.pause()).whenComplete(() async {
      await release;
    });
  }

  @override
  Future<void> playOrPause() => state.playing ||
          (!state.completed &&
              requestedPlaying &&
              (state.buffering || (!usingAlternate && videoAudioFocus != null)))
      ? pauseFromUser()
      : playFromUser();

  @override
  Future<void> stop() {
    _intent(false);
    final release = videoAudioFocus?.release();
    return _call((engine) => engine.stop()).whenComplete(() async {
      await release;
    });
  }

  @override
  Future<void> seek(Duration duration) =>
      _call((engine) => engine.seek(duration));
  @override
  Future<void> setRate(double rate) => _call((engine) => engine.setRate(rate));
  @override
  Future<void> setAudioTrack(AudioTrack track) =>
      _call((engine) => engine.setAudioTrack(track));
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) =>
      _call((engine) => engine.setSubtitleTrack(track));

  @override
  Future<void> dispose() => _closing ??= _dispose(() => super.dispose());

  Future<void> _dispose(Future<void> Function() closeStreams) async {
    _closed = true;
    ++_generation;
    final disposeFocus = videoAudioFocus?.dispose();
    try {
      await Future.wait(
          _subscriptions.map((subscription) => subscription.cancel()));
      _subscriptions.clear();
      await _closingAlternate;
      if (usingAlternate) await _active.dispose();
    } finally {
      try {
        await primary.dispose();
      } finally {
        try {
          await disposeFocus;
        } finally {
          await closeStreams();
        }
      }
    }
  }
}

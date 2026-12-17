import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// One stable single-video player for the page, controls and progress reporter.
/// The default mpv engine also owns the Flutter texture. An alternate engine
/// owns its native surface and may only be attached during playback startup.
/// Stream subscribers do not have to rebind when the startup route changes.
class MobilePlaybackSession extends PlatformPlayer {
  MobilePlaybackSession(this.primary)
      : _active = primary.platform!,
        super(configuration: const PlayerConfiguration()) {
    _bind();
  }

  final Player primary;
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
    forward(s.completed, completedController);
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
    _intent(play);
    final intent = _intentRevision;
    final revision = ++_openRevision;
    final generation = _generation;
    return _call((engine) async {
      await engine.open(playable, play: _requestedPlaying);
      // A late open must not unpause after Home, screen lock, or route exit.
      if (!_closed &&
          generation == _generation &&
          revision == _openRevision &&
          intent != _intentRevision &&
          !_requestedPlaying) {
        await engine.pause();
      }
    });
  }

  @override
  Future<void> play() {
    _intent(true);
    return _call((engine) => engine.play());
  }

  @override
  Future<void> pause() {
    _intent(false);
    return _call((engine) => engine.pause());
  }

  @override
  Future<void> playOrPause() =>
      state.playing || (state.buffering && requestedPlaying) ? pause() : play();

  @override
  Future<void> stop() {
    _intent(false);
    return _call((engine) => engine.stop());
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
        await closeStreams();
      }
    }
  }
}

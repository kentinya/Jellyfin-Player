import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'jellyfin_api.dart';
import 'music_playback_session.dart';
import 'queue_controller.dart';

/// Flutter/engine adapter for the app-wide mini-player.
class AudioSession extends ChangeNotifier {
  final Player player = Player();
  late final _session = MusicPlaybackSession(
    engine: _MediaKitMusicEngine(player),
    onChange: _notifyUi,
  );
  final _subs = <StreamSubscription<dynamic>>[];
  bool _disposed = false;
  Duration _duration = Duration.zero;
  bool _playing = false;

  AudioSession() {
    _subs.add(player.stream.position.listen((_) => _notifyUi()));
    _subs.add(
      player.stream.duration.listen((value) {
        _duration = value;
        _notifyUi();
      }),
    );
    _subs.add(
      player.stream.playing.listen((value) {
        _playing = value;
        _notifyUi();
      }),
    );
    _subs.add(
      player.stream.completed.listen((done) {
        if (done && !_disposed) unawaited(next(completed: true));
      }),
    );
    _subs.add(player.stream.error.listen(_session.engineError));
  }

  void _notifyUi() {
    if (!_disposed) notifyListeners();
  }

  List<JellyfinItem> get queue => _session.queue;
  MusicQueueController? get controller => _session.controller;
  JellyfinItem? get current => _session.current;
  bool get loading => _session.loading;
  bool get playing => _playing;
  String? get error => _session.error;
  Duration get position => _session.position;
  Duration get duration => _duration;

  Future<void> start(
    JellyfinApi api,
    JellyfinItem item,
    List<JellyfinItem> items,
  ) =>
      _session.start(api, item, items);
  Future<void> next({bool completed = false}) =>
      _session.next(completed: completed);
  Future<void> previous() => _session.previous();
  Future<void> select(int index) => _session.select(index);
  void toggleShuffle() => _session.toggleShuffle();
  void cycleRepeat() => _session.cycleRepeat();
  Future<void> stop() => _session.stop();

  @override
  void dispose() {
    _disposed = true;
    for (final subscription in _subs) {
      unawaited(subscription.cancel());
    }
    unawaited(() async {
      try {
        await _session.dispose();
      } finally {
        await player.dispose();
      }
    }());
    super.dispose();
  }
}

class _MediaKitMusicEngine implements MusicPlaybackEngine {
  const _MediaKitMusicEngine(this._player);
  final Player _player;

  @override
  Duration get position => _player.state.position;
  @override
  bool get playing => _player.state.playing;
  @override
  Future<void> prepare() async {
    await _player.handle;
    final native = _player.platform;
    if (native is NativePlayer) {
      await native.setProperty('audio-channels', 'auto');
    }
  }

  @override
  Future<void> open(
    Uri uri, {
    required Map<String, String> headers,
    Duration? start,
  }) =>
      _player.open(Media(uri.toString(), httpHeaders: headers, start: start));

  @override
  Future<void> stop() => _player.stop();
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'desktop_original_playback.dart';
import 'jellyfin_api.dart';
import 'music_playback_session.dart';
import 'music_lyrics.dart';
import 'music_player_bar.dart';
import 'queue_controller.dart';

/// Flutter/engine adapter for the app-wide mini-player.
class AudioSession extends ChangeNotifier implements MusicControls {
  final Player player = Player(
    configuration: const PlayerConfiguration(vo: 'null'),
  );
  late final _engine = _MediaKitMusicEngine(player);
  late final _session = MusicPlaybackSession(
    engine: _engine,
    configureDecoder: _engine.configureDecoder,
    negotiate: (api, item, startAt) =>
        negotiateDesktopOriginal(api, item, startAt: startAt),
    onChange: _notifyUi,
  );
  final _subs = <StreamSubscription<dynamic>>[];
  bool _disposed = false;
  Duration _duration = Duration.zero;
  bool _playing = false;

  AudioSession() {
    _subs.add(player.stream.position.listen((_) => _notifyUi()));
    _subs.add(player.stream.volume.listen((_) => _notifyUi()));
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

  @override
  List<JellyfinItem> get queue => _session.queue;
  @override
  MusicQueueController? get controller => _session.controller;
  @override
  JellyfinItem? get current => _session.current;
  @override
  bool get loading => _session.loading;
  @override
  bool get playing => _playing;
  @override
  double get volume => player.state.volume.clamp(0, 100).toDouble();
  @override
  Future<void> setVolume(double value) =>
      player.setVolume(value.clamp(0, 100).toDouble());
  @override
  String? get error => _session.error;
  @override
  Duration get position => _session.position;
  @override
  Duration get duration {
    final ticks = current?.runTimeTicks;
    if (ticks != null && ticks > 0) {
      return Duration(microseconds: ticks ~/ 10);
    }
    return loading ? Duration.zero : _session.streamOffset + _duration;
  }

  @override
  JellyfinApi? get currentApi => _session.currentApi;

  @override
  Future<List<MusicLyricLine>> fetchLyrics(JellyfinItem track) =>
      _session.fetchLyrics(track);

  @override
  Future<void> playPause() async {
    if (!loading && current != null) await player.playOrPause();
  }

  @override
  Future<void> seek(Duration target) async {
    if (loading || current == null || duration <= Duration.zero) return;
    final relative = target - _session.streamOffset;
    await player.seek(relative < Duration.zero ? Duration.zero : relative);
  }

  Future<void> start(
    JellyfinApi api,
    JellyfinItem item,
    List<JellyfinItem> items,
  ) =>
      _session.start(api, item, items);
  @override
  Future<void> next({bool completed = false}) =>
      _session.next(completed: completed);
  @override
  Future<void> previous() => _session.previous();
  @override
  Future<void> select(int index) => _session.select(index);
  @override
  void toggleShuffle() => _session.toggleShuffle();
  @override
  void cycleRepeat() => _session.cycleRepeat();
  @override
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

bool shouldPreferLibopus({
  required bool isWindows,
  required List<MediaTrackInfo> tracks,
}) {
  // mpv selects the audio track locally. A server default alone cannot
  // identify the codec it will choose from a mixed-codec source.
  final audio = tracks.where((track) => track.type == 'Audio');
  return isWindows &&
      audio.isNotEmpty &&
      audio.every((track) => track.codec?.trim().toLowerCase() == 'opus');
}

class _MediaKitMusicEngine implements MusicPlaybackEngine {
  _MediaKitMusicEngine(this._player);
  final Player _player;
  String? _previousAd;

  @override
  Duration get position => _player.state.position;
  @override
  bool get playing => _player.state.playing;
  @override
  Future<void> prepare() async {
    await _player.handle;
    final native = _player.platform;
    if (native is NativePlayer) {
      await native.setProperty('vid', 'no');
      await native.setProperty('audio-channels', 'auto');
    }
  }

  Future<void> configureDecoder(List<MediaTrackInfo> originalTracks) async {
    final native = _player.platform;
    if (native is NativePlayer) {
      final preferLibopus = shouldPreferLibopus(
        isWindows: defaultTargetPlatform == TargetPlatform.windows,
        tracks: originalTracks,
      );
      if (preferLibopus && _previousAd == null) {
        // Avoid the native Opus decoder's unsupported Ambisonics layout.
        _previousAd = await native.getProperty('ad');
        await native.setProperty('ad', 'libopus');
      } else if (!preferLibopus && _previousAd != null) {
        await native.setProperty('ad', _previousAd!);
        _previousAd = null;
      }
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

import 'dart:async';

import 'package:jellyfin_universal_player/music_playback_session.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_lan_http.dart';
import 'mobile_music_network_source.dart';
import 'mobile_music_system.dart';

abstract interface class MobileMusicEngine implements MusicPlaybackEngine {
  Duration get duration;
  Stream<void> get changes;
  Stream<bool> get completed;
  Stream<String> get errors;
  Future<void> toggle();
  Future<void> setPlaying(bool playing);
  Future<void> seek(Duration position);
  Future<void> pauseForBackground();
  void allowForeground();
  Future<void> dispose();
}

/// Creates no native player until a song is selected.
class NativeMobileMusicEngine implements MobileMusicEngine, MusicNetworkStream {
  NativeMobileMusicEngine({this.resolve});
  final MobileLanMedia Function(Uri)? resolve;
  Player? _player;
  final _changes = StreamController<void>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _background = false;
  bool _networkStream = false;
  bool _lanHlsApplied = false;

  @override
  bool get networkStream => _networkStream;

  void _updateNetworkStream(bool next) {
    if (_networkStream == next) return;
    _networkStream = next;
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Duration get position => _player?.state.position ?? Duration.zero;
  @override
  Duration get duration => _player?.state.duration ?? Duration.zero;
  @override
  bool get playing => _player?.state.playing ?? false;
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<String> get errors => _errors.stream;

  @override
  Future<void> prepare() async {
    if (_player != null) return;
    final player = Player();
    _player = player;
    _subscriptions.addAll([
      player.stream.position.listen((_) => _changes.add(null)),
      player.stream.duration.listen((_) => _changes.add(null)),
      player.stream.playing.listen((_) => _changes.add(null)),
      player.stream.completed.listen(_completed.add),
      player.stream.error.listen(_errors.add),
    ]);
  }

  @override
  Future<void> open(
    Uri uri, {
    required Map<String, String> headers,
    Duration? start,
  }) async {
    final media = resolve?.call(uri) ?? MobileLanMedia(uri, headers);
    if (media.relay) {
      final native = _player!.platform;
      if (native is! NativePlayer) throw StateError('本地安全播放不可用');
      await protectLanMpv(native, hls: media.hls);
      _lanHlsApplied = media.hls;
    } else if (_player?.platform case final NativePlayer native
        when _lanHlsApplied) {
      await clearLanMpvHls(native);
      _lanHlsApplied = false;
    }
    _updateNetworkStream(
      isRemoteMusicStream(media.url, trustedRelay: media.relay),
    );
    try {
      await _player!.open(
        Media(media.url.toString(), httpHeaders: media.headers, start: start),
        play: !_background,
      );
      if (_background) await _player?.pause();
    } catch (_) {
      _updateNetworkStream(false);
      rethrow;
    }
  }

  @override
  Future<void> toggle() async {
    if (!_background) await _player?.playOrPause();
  }

  @override
  Future<void> setPlaying(bool playing) async {
    if (playing && !_background) {
      await _player?.play();
    } else if (!playing) {
      await _player?.pause();
    }
  }

  @override
  Future<void> seek(Duration position) async => _player?.seek(position);

  @override
  Future<void> pauseForBackground() async {
    _background = true;
    await _player?.pause();
  }

  @override
  void allowForeground() => _background = false;

  @override
  Future<void> stop() async {
    _updateNetworkStream(false);
    await _player?.stop();
  }

  @override
  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _networkStream = false;
    await _player?.dispose();
    _player = null;
    await Future.wait([_changes.close(), _completed.close(), _errors.close()]);
  }
}

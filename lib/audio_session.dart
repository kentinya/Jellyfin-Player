import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'jellyfin_api.dart';
import 'queue_controller.dart';

/// Application-owned audio player: route changes never dispose this session.
class AudioSession extends ChangeNotifier {
  final Player player = Player();
  JellyfinApi? _api;
  PlaybackPlan? _plan;
  List<JellyfinItem> queue = [];
  MusicQueueController? controller;
  JellyfinItem? current;
  bool loading = false;
  bool playing = false;
  String? error;
  Duration position = Duration.zero;
  Duration _resumeOffset = Duration.zero;
  Duration duration = Duration.zero;
  Timer? _heartbeat;
  final List<StreamSubscription<dynamic>> _subs = [];
  int _generation = 0;
  bool _started = false;
  String? _activePlayMethod;
  bool _disposed = false;

  AudioSession() {
    _subs.add(player.stream.position.listen((value) { position = _resumeOffset + value; notifyListeners(); }));
    _subs.add(player.stream.duration.listen((value) { duration = value; notifyListeners(); }));
    _subs.add(player.stream.playing.listen((value) { playing = value; notifyListeners(); }));
    _subs.add(player.stream.completed.listen((done) {
      if (done && !_disposed) unawaited(next(completed: true));
    }));
    _subs.add(player.stream.error.listen((value) {
      error = value; notifyListeners();
    }));
  }

  Future<void> start(JellyfinApi api, JellyfinItem item, List<JellyfinItem> items) async {
    final tracks = items.where((entry) => entry.isAudio).toList();
    if (!tracks.any((entry) => entry.id == item.id)) tracks.insert(0, item);
    _api = api;
    queue = tracks;
    controller = MusicQueueController(length: tracks.length,
      index: tracks.indexWhere((entry) => entry.id == item.id));
    await _open(item);
  }

  Future<void> _stopReport() async {
    final plan = _plan;
    final api = _api;
    if (_started && plan != null && api != null) {
      _started = false;
      try { await api.reportPlayback('stopped', plan, position: position); } catch (_) {}
    }
  }

  Future<void> _open(JellyfinItem item) async {
    final generation = ++_generation;
    loading = true; error = null; notifyListeners();
    await _stopReport();
    current = item; _plan = null;
    try {
      final api = _api!;
      final latest = await api.refreshPlaybackItem(item);
      final sources = await api.negotiateSources(latest);
      if (generation != _generation) return;
      if (sources.isEmpty) throw StateError('没有可播放的音频源');
      final plan = sources.first;
      _plan = plan;
      var usingTranscode = false;
      _resumeOffset = Duration.zero;
      await player.handle;
      final nativePlayer = player.platform;
      if (nativePlayer is NativePlayer) await nativePlayer.setProperty('audio-channels', 'auto');
      Future<void> openUrl(Uri url) async {
        await player.open(Media(url.toString(), httpHeaders: api.mediaHeaders,
          start: !usingTranscode && latest.resumeAt > Duration.zero ? latest.resumeAt : null));
      }
      try {
        await openUrl(plan.preferredUrl);
      } catch (_) {
        if (!plan.canFallback || plan.transcodeUrl == null) rethrow;
        usingTranscode = true;
        _resumeOffset = latest.resumeAt;
        await openUrl(plan.transcodeUrl!);
      }
      if (generation != _generation) return;
      _activePlayMethod = usingTranscode ? 'Transcode' : plan.playMethod;
      if (!usingTranscode) _resumeOffset = Duration.zero;
      position = _resumeOffset + player.state.position;
      await api.reportPlayback('start', plan, position: latest.resumeAt > Duration.zero
        ? latest.resumeAt : player.state.position, playMethod: _activePlayMethod);
      _started = true;
      _heartbeat ??= Timer.periodic(const Duration(seconds: 10), (_) => unawaited(_progress()));
    } catch (e) {
      if (generation == _generation) error = '$e';
    } finally {
      if (generation == _generation) { loading = false; notifyListeners(); }
    }
  }

  Future<void> _progress() async {
    if (!_started || _plan == null || _api == null) return;
    try {
      await _api!.reportPlayback('progress', _plan!, position: _resumeOffset + player.state.position,
        paused: !player.state.playing, playMethod: _activePlayMethod ?? _plan!.playMethod);
    } catch (_) { /* Restore on the next heartbeat; keep playback uninterrupted. */ }
  }

  Future<void> next({bool completed = false}) async {
    final index = controller?.next(completed: completed);
    if (index != null) await _open(queue[index]);
  }
  Future<void> previous() async {
    final index = controller?.previous();
    if (index != null) await _open(queue[index]);
  }
  Future<void> select(int index) async {
    controller?.select(index);
    await _open(queue[index]);
  }
  void toggleShuffle() { controller?.shuffle = !(controller?.shuffle ?? false); notifyListeners(); }
  void cycleRepeat() {
    if (controller == null) return;
    controller!.repeat = RepeatMode.values[(controller!.repeat.index + 1) % RepeatMode.values.length];
    notifyListeners();
  }
  Future<void> stop() async {
    ++_generation;
    _heartbeat?.cancel(); _heartbeat = null;
    await _stopReport();
    await player.stop();
    current = null; queue = []; controller = null; _plan = null; _api = null; _activePlayMethod = null;
    notifyListeners();
  }
  @override
  void dispose() {
    _disposed = true;
    _heartbeat?.cancel();
    for (final subscription in _subs) { unawaited(subscription.cancel()); }
    unawaited(player.dispose());
    super.dispose();
  }
}

import 'dart:async';

import 'jellyfin_api.dart';

/// Shared Jellyfin reporting for both video and the application music player.
///
/// Callers own the playback session, position/offset calculation and when to
/// retry failed start or progress events. This does not control the decoder.
class PlaybackReporter {
  const PlaybackReporter(this._api);

  final JellyfinApi _api;
  static const heartbeatInterval = Duration(seconds: 10);

  static Timer heartbeat(Future<void> Function() tick) =>
      Timer.periodic(heartbeatInterval, (_) => unawaited(tick()));

  Future<void> start(
    PlaybackPlan plan, {
    required Duration position,
    bool paused = false,
    String? playMethod,
  }) => _api.reportPlayback(
    'start',
    plan,
    position: position,
    paused: paused,
    playMethod: playMethod ?? plan.playMethod,
  );

  Future<void> progress(
    PlaybackPlan plan, {
    required Duration position,
    required bool paused,
    String? playMethod,
  }) => _api.reportPlayback(
    'progress',
    plan,
    position: position,
    paused: paused,
    playMethod: playMethod ?? plan.playMethod,
  );

  /// Stop is best effort and may have a shorter deadline on app close.
  Future<void> stop(
    PlaybackPlan plan, {
    required Duration position,
    Duration? deadline,
  }) async {
    try {
      final report = _api.reportPlayback('stopped', plan, position: position);
      await (deadline == null ? report : report.timeout(deadline));
    } catch (_) {
      // Leaving playback should not depend on reachability of the server.
    }
  }
}

import 'dart:async';

import 'jellyfin_api.dart';
import 'playback_reporter.dart';

/// Keeps Jellyfin events in order without putting server I/O on the path to
/// displaying or switching a video. No more than one update per active
/// session is queued; the heartbeat will pick up the next current position.
class VideoPlaybackReporting {
  VideoPlaybackReporting(
    this._reporter, {
    required this.onSyncStatus,
    required this.canSend,
  });

  final PlaybackReporter _reporter;
  final void Function(bool failed) onSyncStatus;
  final bool Function() canSend;
  Future<void> _tail = Future<void>.value();
  _ReportSession? _active;

  void begin(PlaybackPlan plan,
      {required Duration position,
      required bool paused,
      required String playMethod}) {
    final current = _active;
    if (current != null &&
        identical(current.plan, plan) &&
        current.playMethod == playMethod) {
      return;
    }
    if (current != null) unawaited(end(current.plan, position: position));
    final session = _ReportSession(plan, playMethod);
    _active = session;
    _report(session, position: position, paused: paused, progress: false);
  }

  void progress({required Duration position, required bool paused}) {
    final session = _active;
    if (session != null) {
      _report(session, position: position, paused: paused, progress: true);
    }
  }

  void _report(_ReportSession session,
      {required Duration position,
      required bool paused,
      required bool progress}) {
    if (session.updateQueued) return;
    session.updateQueued = true;
    unawaited(_enqueue(() async {
      try {
        if (!identical(_active, session) || !canSend()) return;
        if (!session.started) {
          session.attemptedStart = true;
          await _reporter.start(session.plan,
              position: position,
              paused: paused,
              playMethod: session.playMethod);
          session.started = true;
        }
        if (!identical(_active, session) || !canSend()) return;
        if (progress) {
          await _reporter.progress(session.plan,
              position: position,
              paused: paused,
              playMethod: session.playMethod);
        }
        if (identical(_active, session) && canSend()) onSyncStatus(false);
      } catch (_) {
        if (identical(_active, session) && canSend()) onSyncStatus(true);
      } finally {
        session.updateQueued = false;
      }
    }));
  }

  /// Snapshot the final position and queue the stop behind any in-flight
  /// start/progress. Skip never-reported superseded selections, but preserve
  /// an explicit exit's progress even if its start had not gone out yet.
  Future<void> end(PlaybackPlan plan,
      {required Duration position, bool saveOnExit = false}) {
    final session = _active;
    if (session == null || !identical(session.plan, plan)) return _tail;
    _active = null;
    return _enqueue(() async {
      if ((session.attemptedStart || saveOnExit) && canSend()) {
        await _reporter.stop(session.plan, position: position);
      }
    });
  }

  Future<void> _enqueue(Future<void> Function() work) {
    _tail = _tail.then((_) => work()).catchError((Object _, StackTrace __) {});
    return _tail;
  }
}

class _ReportSession {
  _ReportSession(this.plan, this.playMethod);
  final PlaybackPlan plan;
  final String playMethod;
  bool attemptedStart = false;
  bool started = false;
  bool updateQueued = false;
}

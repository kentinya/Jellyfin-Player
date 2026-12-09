import 'dart:async';

/// Hide immediately; stop reports are best effort and bounded by one shared
/// deadline, rather than waiting for each server request sequentially.
Future<void> closeCinemaWindow({
  required Future<void> Function() hide,
  required Future<void> Function() destroy,
  required List<Future<void> Function()> flush,
  Duration budget = const Duration(seconds: 2),
}) async {
  Future<void> attempt(Future<void> Function() action) async {
    try { await action(); } catch (_) { /* Close must always complete. */ }
  }
  try {
    await attempt(hide).timeout(const Duration(milliseconds: 250), onTimeout: () {});
    await Future.wait(flush.map(attempt)).timeout(budget, onTimeout: () => <void>[]);
  } finally {
    await destroy();
  }
}

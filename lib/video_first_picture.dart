import 'dart:async';

/// mpv exposes gpu-next's measurements under "fresh" and "redraw". Only a
/// fresh pass is evidence of a new video frame (an idle redraw is not).
bool hasFreshVideoPass(String passes) {
  final fresh = passes.split('redraw:').first;
  return fresh.startsWith('fresh:') &&
      fresh.split('\n').any((line) => line.trimLeft().startsWith('- '));
}

/// Poll only during initial entry. Return false if opening was superseded or
/// if the output does not expose render evidence within the bound.
Future<bool> waitForNativeVideoPicture({
  required Future<String> Function() readPasses,
  required bool Function() isCurrent,
  Duration limit = const Duration(milliseconds: 1800),
  Duration interval = const Duration(milliseconds: 40),
}) async {
  final clock = Stopwatch()..start();
  while (isCurrent() && clock.elapsed < limit) {
    // The caller uses a synchronous libmpv property query behind this Future.
    try {
      if (hasFreshVideoPass(await readPasses())) return isCurrent();
    } catch (_) {
      return false;
    }
    if (!isCurrent()) return false;
    await Future<void>.delayed(interval);
  }
  return false;
}

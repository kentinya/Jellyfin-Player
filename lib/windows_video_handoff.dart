import 'dart:async';

// On Windows the HDR plugin enables DWM alpha before showing the separate
// native video window. Keep painting Flutter's opaque background until the
// attach reply confirms there is a window behind it.
Future<bool> attachWindowsVideoHost({
  required Future<bool> Function() attach,
  required bool Function() canReveal,
  required void Function() reveal,
}) async {
  if (!await attach() || !canReveal()) return false;
  reveal();
  return true;
}

// Restore the opaque frame before letting the plugin remove that window.
// On route return the caller can defer awaiting detach until player disposal.
Future<void> detachWindowsVideoHost({
  required void Function() cover,
  required Future<void> Function() afterFrame,
  required Future<void> Function() detach,
  bool waitForDetach = true,
}) async {
  cover();
  await afterFrame();
  final release = detach();
  if (waitForDetach) {
    await release;
  } else {
    unawaited(release);
  }
}

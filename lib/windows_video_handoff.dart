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
Future<void> detachWindowsVideoHost({
  required void Function() cover,
  required Future<void> Function() afterFrame,
  required Future<void> Function() detach,
}) async {
  cover();
  await afterFrame();
  await detach();
}

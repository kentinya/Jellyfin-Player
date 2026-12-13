/// Explicit local recovery. The caller captures the current audio track and
/// guards every operation against a stale playback window.
Future<bool> requestDefaultVideoPcm({
  required String trackId,
  required bool Function() isCurrent,
  required Future<void> Function(String name, String value) write,
}) async {
  if (trackId == 'no' || trackId.isEmpty) return false;
  const pcm = [
    ('audio-spdif', ''),
    ('audio-exclusive', 'no'),
    ('audio-device', 'auto')
  ];
  for (final (name, value) in pcm) {
    if (!isCurrent()) return false;
    await write(name, value);
  }
  if (!isCurrent()) return false;
  // Re-attach even if opening the last device disabled the audio chain.
  // Re-select the same track rather than reopening media or seeking.
  try {
    await write('aid', 'no');
  } finally {
    if (isCurrent()) await write('aid', trackId);
  }
  return isCurrent();
}

/// Gives mpv's own hardware fallback time to work. A separate reopen is
/// permitted only once, before decoded video, for the current player instance.
class MobileStartupRecovery {
  bool _decoded = false, _pending = false, _attempted = false;

  bool get decoded => _decoded;
  bool get pending => _pending;
  bool get attempted => _attempted;

  static bool looksLikeHardwareFailure(String text) {
    final s = text.toLowerCase();
    // Generic demux, auth, network or audio failures aren't decoder evidence.
    if (RegExp(
            r'https?://|\bhttps?\b|\b401\b|\b403\b|\b404\b|\btls\b|\bnetwork\b|\bconnection\b|audio decoder')
        .hasMatch(s)) {
      return false;
    }
    if (RegExp(r'fall(?:ing)? back to software decod').hasMatch(s)) return true;
    final hardware =
        RegExp(r'hwdec|hardware decod|mediacodec|media codec').hasMatch(s);
    final failure = RegExp(
            r'fail|error|cannot|could not|unable|unsupported|not supported|exception|fall(?:ing)? back')
        .hasMatch(s);
    return hardware && failure;
  }

  static bool networkFailure(String text) {
    final s = text.toLowerCase();
    return RegExp(
            r'\bhttp(?:s)?\b|\b401\b|\b403\b|\b404\b|\btls\b|\bnetwork\b|\bconnection\b|timed out')
        .hasMatch(s);
  }

  bool observeLog(
      {required String prefix, required String level, required String text}) {
    if (_decoded || _pending || _attempted) return false;
    final definitelyVideo = prefix == 'vd' ||
        prefix.startsWith('vd/') ||
        prefix.startsWith('ffmpeg/video') ||
        prefix == 'mediacodec';
    if (!definitelyVideo ||
        (level != 'warn' && level != 'error') ||
        !looksLikeHardwareFailure(text)) {
      return false;
    }
    return _pending = true;
  }

  /// A post-decoder frame description is evidence local decode recovered;
  /// do not restart mpv simply because its initial probing logged a failure.
  void decodedFrame() {
    _decoded = true;
    _pending = false;
  }

  void cancelPending() => _pending = false;

  bool takeRetry() {
    if (!_pending || _decoded || _attempted) return false;
    _pending = false;
    _attempted = true;
    return true;
  }

  static Future<bool> restartSameOriginal<S>({
    required S source,
    required bool Function() stillCurrent,
    required Future<void> Function() stop,
    required Future<bool> Function() selectSoftwareAndReadBack,
    required Future<void> Function(S source) reopen,
  }) async {
    if (!stillCurrent()) return false;
    await stop();
    if (!stillCurrent()) return false;
    if (!await selectSoftwareAndReadBack() || !stillCurrent()) return false;
    await reopen(source);
    return true;
  }
}

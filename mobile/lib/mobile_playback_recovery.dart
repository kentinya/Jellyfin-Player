/// A playback session may recover from one video decoder error after it
/// has decoded video. The startup plan owns its own attempt history.
class MobilePlaybackRecovery {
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

  bool observeRuntimeError(String text) {
    if (!_decoded ||
        _pending ||
        _attempted ||
        networkFailure(text) ||
        !looksLikeHardwareFailure(text) ||
        RegExp(r'fall(?:ing)? back to software decod', caseSensitive: false)
            .hasMatch(text)) {
      return false;
    }
    return _pending = true;
  }

  /// A post-decoder frame description is evidence local decode recovered;
  /// do not restart mpv simply because its initial probing logged a failure.
  void decodedFrame() {
    _decoded = true;
    cancelPending();
  }

  void cancelPending() {
    _pending = false;
  }

  bool takeRetry() {
    if (!_pending || _attempted) return false;
    cancelPending();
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

/// A failed hardware decoder affects this selection, never the saved
/// playback preference. Episode/source changes can try hardware again.
class VideoDecodeRecovery {
  bool _software = false;

  bool canRetry(bool hardwarePreferred) => hardwarePreferred && !_software;
  String hwdec(bool hardwarePreferred) =>
      canRetry(hardwarePreferred) ? 'auto-safe' : 'no';

  bool trySoftware(bool hardwarePreferred) {
    if (!canRetry(hardwarePreferred)) return false;
    _software = true;
    return true;
  }

  void reset() => _software = false;
}

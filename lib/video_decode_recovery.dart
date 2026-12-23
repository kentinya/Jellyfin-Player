bool canProbeMissingHevcFrame({
  required bool isWindows,
  required bool canRetrySoftware,
  required String? codec,
}) =>
    isWindows && canRetrySoftware && codec?.toLowerCase() == 'hevc';

bool shouldRetryMissingHevcFrame({
  required bool isWindows,
  required bool canRetrySoftware,
  required String? codec,
  required bool idleActive,
  required bool eofReached,
  required String? videoWidth,
  required String? openingError,
  required bool isCurrentEntry,
}) =>
    canProbeMissingHevcFrame(
      isWindows: isWindows,
      canRetrySoftware: canRetrySoftware,
      codec: codec,
    ) &&
    isCurrentEntry &&
    openingError == null &&
    (idleActive || eofReached) &&
    (int.tryParse(videoWidth ?? '') ?? 0) <= 0;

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

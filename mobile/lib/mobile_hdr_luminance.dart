/// Peak of the HDR render target, not the current physical panel brightness.
class MobileHdrTargetPeak {
  const MobileHdrTargetPeak._(this.nits, this.source);

  final int nits;
  final String source;

  // The integer nit range accepted by libmpv's target-peak option.
  static const minNits = 10;
  static const maxNits = 10000;
  static const fallbackNits = 1000;

  static bool isValid(num? nits) =>
      nits != null && nits.isFinite && nits >= minNits && nits <= maxNits;

  static int? parseManual(String value) {
    final text = value.trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(text)) return null;
    final nits = int.tryParse(text);
    return isValid(nits) ? nits : null;
  }

  static MobileHdrTargetPeak resolve({int? manualNits, double? systemNits}) {
    if (manualNits != null && isValid(manualNits)) {
      return MobileHdrTargetPeak._(manualNits, '手动校准');
    }
    if (systemNits != null && isValid(systemNits)) {
      return MobileHdrTargetPeak._(systemNits.round(), '系统报告');
    }
    return const MobileHdrTargetPeak._(fallbackNits, '兼容默认');
  }

  String get label => '$nits nit（$source）';
}

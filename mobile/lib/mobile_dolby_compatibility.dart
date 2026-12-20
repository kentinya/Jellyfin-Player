import 'mobile_hdr_format.dart';

/// Only profiles with an explicitly identified, independently playable base.
MobileHdrFormat? mobileDolbyCompatibleBase(MobileHdrSourceKind? source) =>
    switch (source) {
      MobileHdrSourceKind.dv7 || MobileHdrSourceKind.dv81 => MobileHdrFormat.hdr10,
      MobileHdrSourceKind.dv82 => MobileHdrFormat.sdrBase,
      MobileHdrSourceKind.dv84 => MobileHdrFormat.hlg,
      _ => mobileAv1Dolby10Base(source),
    };

/// Keep the EGL window usable by both Dolby processing and its compatible
/// base, so the player can render either from the same open source.
List<String> mobileLocalDolbyDisplayModes(
  MobileHdrSourceKind source, Set<int> displays,
) {
  final base = mobileDolbyCompatibleBase(source);
  final modes = mobileProcessedDisplayModes(source, true, displays);
  return switch (base) {
    MobileHdrFormat.hdr10 => modes.where((mode) => mode != 'hlg').toList(),
    MobileHdrFormat.hlg => modes.where((mode) => mode != 'pq').toList(),
    _ => modes,
  };
}

bool isSameEditionDolbyBase({
  required String originalId,
  required MobileHdrRoute? originalRoute,
  required String fallbackId,
  required MobileHdrRoute? fallbackRoute,
}) {
  final base = mobileDolbyCompatibleBase(originalRoute?.source);
  return originalId.isNotEmpty &&
      originalId == fallbackId &&
      originalRoute?.output.dolbyProfile != null &&
      base != null &&
      fallbackRoute != null &&
      fallbackRoute.baseLayer &&
      originalRoute?.source == fallbackRoute.source &&
      (fallbackRoute.output == base ||
          (base == MobileHdrFormat.hdr10 &&
              fallbackRoute.output == MobileHdrFormat.hdr10Plus));
}

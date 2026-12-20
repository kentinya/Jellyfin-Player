import 'mobile_hdr_format.dart';

/// Only profiles with an explicitly identified, independently playable base.
MobileHdrFormat? mobileDolbyCompatibleBase(MobileHdrSourceKind? source) =>
    switch (source) {
      MobileHdrSourceKind.dv7 || MobileHdrSourceKind.dv81 => MobileHdrFormat.hdr10,
      MobileHdrSourceKind.dv82 => MobileHdrFormat.sdrBase,
      MobileHdrSourceKind.dv84 => MobileHdrFormat.hlg,
      _ => mobileAv1Dolby10Base(source),
    };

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

import 'dart:async';

import 'package:flutter/material.dart';

enum MobileOutputSignal {
  sdr,
  hdr,
  dolbyVision;

  static MobileOutputSignal? fromTransfer(
    String? transfer, {
    bool nativeDolby = false,
  }) {
    return switch (transfer?.trim().toLowerCase()) {
      'pq' ||
      'smpte2084' ||
      'st2084' =>
        nativeDolby ? MobileOutputSignal.dolbyVision : MobileOutputSignal.hdr,
      'hlg' || 'arib-std-b67' => MobileOutputSignal.hdr,
      'sdr' ||
      'bt.1886' ||
      'bt1886' ||
      'bt.709' ||
      'bt709' ||
      'srgb' =>
        MobileOutputSignal.sdr,
      _ => null,
    };
  }
}

/// Momentary, per-playback output indicator. Unknown readback clears the view
/// without re-arming a brief signal drop; an actual SDR/HDR handoff re-arms it.
class MobileOutputBadgeController extends ValueNotifier<MobileOutputSignal?> {
  MobileOutputBadgeController({
    this.visibleFor = const Duration(milliseconds: 2400),
  }) : super(null);

  final Duration visibleFor;
  MobileOutputSignal? _lastKnown;
  Timer? _timer;

  void observe(MobileOutputSignal? signal) {
    if (signal == null || signal == MobileOutputSignal.sdr) {
      if (signal != null) _lastKnown = signal;
      _timer?.cancel();
      value = null;
      return;
    }
    if (_lastKnown == signal) return;
    _lastKnown = signal;
    _timer?.cancel();
    value = signal;
    _timer = Timer(visibleFor, () => value = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class MobileOutputBadge extends StatelessWidget {
  const MobileOutputBadge({super.key, required this.controller});
  final MobileOutputBadgeController controller;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Positioned(
      // Below the back button, but keep the indicator in the left corner
      // rather than attaching it to the bottom playback controls.
      left: padding.left + 20,
      top: padding.top + 66,
      child: IgnorePointer(
        child: ValueListenableBuilder<MobileOutputSignal?>(
          valueListenable: controller,
          builder: (context, signal, _) {
            if (signal == null || signal == MobileOutputSignal.sdr) {
              return const SizedBox.shrink();
            }
            final dolby = signal == MobileOutputSignal.dolbyVision;
            return TweenAnimationBuilder<double>(
              key: ValueKey(signal),
              tween: Tween(begin: 0, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              builder: (context, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xd612161d),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0x42ffffff)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  child: Text(
                    dolby ? '杜比视界' : 'HDR',
                    style: TextStyle(
                      color: dolby
                          ? const Color(0xffe2d8ff)
                          : const Color(0xffffe0a5),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: dolby ? .2 : 1,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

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
    bool waitForPicture = false,
  })  : _picturePresented = !waitForPicture,
        super(null);

  final Duration visibleFor;
  MobileOutputSignal? _lastKnown;
  Timer? _timer;
  bool _picturePresented;

  void picturePresented() {
    _picturePresented = true;
    _lastKnown = null;
    _timer?.cancel();
    value = null;
  }

  void observe(MobileOutputSignal? signal) {
    if (!_picturePresented) return;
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
      // Keep clear of the top action row and display cutout.
      left: padding.left + 20,
      top: padding.top + 66,
      child: IgnorePointer(
        child: ValueListenableBuilder<MobileOutputSignal?>(
          valueListenable: controller,
          builder: (context, signal, _) {
            final show = signal != null && signal != MobileOutputSignal.sdr;
            final reduceMotion = MediaQuery.disableAnimationsOf(context);
            final child = show
                ? _OutputLabel(key: ValueKey(signal), signal: signal)
                : const SizedBox.shrink();
            if (reduceMotion) return child;
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              reverseDuration: const Duration(milliseconds: 520),
              switchInCurve: Curves.easeInOutCubic,
              switchOutCurve: Curves.easeInOutCubic,
              transitionBuilder: (child, animation) => SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(-1.4, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [
                  // Fade the outgoing label when clearing. On HDR/Dolby
                  // handoffs, never lay the two badges over each other.
                  if (!show && previous.isNotEmpty) previous.last,
                  if (current != null) current,
                ],
              ),
              child: child,
            );
          },
        ),
      ),
    );
  }
}

class _OutputLabel extends StatelessWidget {
  const _OutputLabel({super.key, required this.signal});

  final MobileOutputSignal signal;

  @override
  Widget build(BuildContext context) {
    final dolby = signal == MobileOutputSignal.dolbyVision;
    final palette = CinemaGlassPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: .92),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.edge),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Text(
          dolby ? '杜比视界' : 'HDR',
          style: TextStyle(
            color: palette.isDark
                ? (dolby ? const Color(0xffe2d8ff) : const Color(0xffffe0a5))
                : (dolby ? const Color(0xff56338b) : const Color(0xff725016)),
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: dolby ? .2 : 1,
          ),
        ),
      ),
    );
  }
}

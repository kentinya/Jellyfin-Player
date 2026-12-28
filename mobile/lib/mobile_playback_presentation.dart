import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One presentation lifetime per play action, including any next episodes.
/// Rotation requests are serialized so a pending landscape request cannot
/// leave the library locked after the route closes.
class MobilePlaybackPresentation {
  bool _entered = false;
  bool _closed = false;
  Future<void> _work = Future<void>.value();

  bool isFullscreen(FlutterView? view) {
    if (!_entered || _closed || view == null) return false;
    // Requesting immersive landscape does not guarantee a full-sized window.
    final size = view.physicalSize;
    return !size.isEmpty && size == view.display.size;
  }

  Future<void> prepareEntrance(
    FlutterView view, {
    required bool Function() current,
  }) async {
    final binding = WidgetsBinding.instance;
    // Commit the opaque cover before changing the window or attaching video.
    await binding.endOfFrame;
    if (_closed || !current()) return;
    final size = view.physicalSize;
    // Android may ignore this request in large-screen or multi-window mode.
    // After a brief wait, use the actual viewport, including portrait.
    final rotation =
        !_entered && size.width < size.height ? _LandscapeWait(view) : null;
    try {
      await Future.wait([
        enter(),
        if (rotation != null) rotation.ready,
      ]).timeout(const Duration(milliseconds: 650), onTimeout: () => []);
    } finally {
      rotation?.dispose();
    }
    if (!_closed && current()) await binding.endOfFrame;
  }

  Future<void> enter() {
    if (_closed || _entered) return _work;
    _entered = true;
    return _enqueue(true);
  }

  Future<void> release() {
    if (_closed) return _work;
    _closed = true;
    return _entered ? _enqueue(false) : _work;
  }

  Future<void> _enqueue(bool landscape) => _work = _work.then((_) async {
        try {
          await SystemChrome.setPreferredOrientations(landscape
              ? const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              : const []);
        } catch (_) {
          // Android may not apply an orientation request on every display.
        }
        try {
          await SystemChrome.setEnabledSystemUIMode(landscape
              ? SystemUiMode.immersiveSticky
              : SystemUiMode.edgeToEdge);
        } catch (_) {
          // System UI restrictions should never interrupt playback.
        }
      });
}

class _LandscapeWait with WidgetsBindingObserver {
  _LandscapeWait(this.view) {
    WidgetsBinding.instance.addObserver(this);
  }

  final FlutterView view;
  final _ready = Completer<void>();
  Future<void> get ready => _ready.future;

  @override
  void didChangeMetrics() {
    final size = view.physicalSize;
    if (size.height > 0 && size.width > size.height) dispose();
  }

  void dispose() {
    if (_ready.isCompleted) return;
    WidgetsBinding.instance.removeObserver(this);
    _ready.complete();
  }
}

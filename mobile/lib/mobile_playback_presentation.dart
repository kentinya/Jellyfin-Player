import 'package:flutter/services.dart';

/// One presentation lifetime per play action, including any next episodes.
/// Rotation requests are serialized so a pending landscape request cannot
/// leave the library locked after the route closes.
class MobilePlaybackPresentation {
  bool _landscape = false;
  bool _closed = false;
  Future<void> _work = Future<void>.value();

  Future<void> setLandscape(bool value) {
    if (_closed || value == _landscape) return _work;
    _landscape = value;
    return _enqueue(value);
  }

  Future<void> release() {
    if (_closed) return _work;
    _closed = true;
    if (_landscape) {
      _landscape = false;
      return _enqueue(false);
    }
    return _work;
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

import 'package:flutter/foundation.dart';

/// The narrow handoff between the video route and the desktop shell.
/// The route owns the player; the shell owns app shutdown and compositing.
class VideoPlaybackHost {
  VideoPlaybackHost({required this.stopMusic});

  final Future<void> Function() stopMusic;
  final _nativeVideoVisible = ValueNotifier<bool>(false);
  Future<void> Function()? _flushVideoProgress;
  bool _isClosing = false;

  ValueListenable<bool> get nativeVideoVisible => _nativeVideoVisible;
  bool get isClosing => _isClosing;

  void setNativeVideoVisible(bool visible) =>
      _nativeVideoVisible.value = visible;

  void setProgressFlusher(Future<void> Function()? flush) =>
      _flushVideoProgress = flush;

  /// Mark the app as closing before the route starts its final save.
  Future<void> Function()? beginClose() {
    _isClosing = true;
    return _flushVideoProgress;
  }

  void dispose() => _nativeVideoVisible.dispose();
}

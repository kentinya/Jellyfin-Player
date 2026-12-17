import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

enum MobilePipRenderPath { texture, nativeHdr, media3 }

/// All three paths keep their existing player. A visible widget or a source
/// label alone is not evidence that the underlying route can show a frame.
bool mobilePipCanEnter({
  required MobilePipRenderPath path,
  required bool ready,
  required bool textureDecoded,
  required bool nativeVerified,
  required bool media3Verified,
  required bool recovering,
  required bool completed,
  required bool background,
}) =>
    ready &&
    !recovering &&
    !completed &&
    !background &&
    switch (path) {
      MobilePipRenderPath.texture => textureDecoded,
      MobilePipRenderPath.nativeHdr => nativeVerified,
      MobilePipRenderPath.media3 => media3Verified,
    };

/// Explicit, route-scoped permission to keep the current video running.
class MobileVideoPip {
  MobileVideoPip({
    required this.onBackground,
    required this.onVisible,
    required this.onCommand,
    this.onFullSize,
    this.channel = const MethodChannel('app.jellyfincinema/video_pip'),
  }) {
    channel.setMethodCallHandler(_event);
  }

  final MethodChannel channel;
  final VoidCallback onBackground, onVisible;
  final VoidCallback? onFullSize;
  final void Function(bool play) onCommand;
  static int _nextOwner = 0;
  int _owner = 0;
  final compact = ValueNotifier(false);
  bool _requested = false, _active = false, _hidden = false, _disposed = false;
  bool _stopped = false;
  int _modeEpoch = 0;
  Timer? _awaitingMode;
  bool get blocksAutoplay => _requested || _active || _awaitingMode != null;
  bool get fullSizeVisible =>
      !_hidden && !_stopped && !blocksAutoplay && !_disposed;

  Future<bool> supported() async {
    try {
      return await channel.invokeMethod<bool>('supported') == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> enter({
    required double aspect,
    required bool playing,
    required Future<void> Function() prepare,
    required bool Function() current,
  }) async {
    if (_disposed || blocksAutoplay) return false;
    _requested = true;
    _owner = ++_nextOwner;
    compact.value = true;
    var entered = false;
    final epoch = _modeEpoch;
    try {
      await prepare();
      if (!_disposed && !_hidden && current()) {
        entered = await channel.invokeMethod<bool>('enter', {
              'owner': _owner,
              'aspect': aspect,
              'playing': playing,
            }).timeout(const Duration(seconds: 2)) ==
            true;
      }
    } catch (_) {
      // The OS may disallow small windows even on capable devices.
    } finally {
      if (!_disposed) {
        _requested = false;
        if (entered && epoch == _modeEpoch) {
          _awaitingMode = Timer(const Duration(seconds: 2), () {
            _awaitingMode = null;
            compact.value = _active;
            if (_hidden && !_active) onBackground();
          });
        }
        compact.value = _active || _awaitingMode != null;
        if (_hidden && !blocksAutoplay) onBackground();
      }
    }
    return entered;
  }

  Future<void> _event(MethodCall call) async {
    if (_disposed ||
        _owner == 0 ||
        (call.arguments as Map?)?['owner'] != _owner) {
      return;
    }
    switch (call.method) {
      case 'mode':
        _modeEpoch++;
        _awaitingMode?.cancel();
        _awaitingMode = null;
        final wasActive = _active;
        _active = (call.arguments as Map)['active'] == true;
        compact.value = _active;
        if (_active && !_stopped) {
          if (!wasActive) _hidden = true; // Full size needs Activity resume.
          onVisible();
        } else if (wasActive && fullSizeVisible) {
          onFullSize?.call();
        }
      case 'stopped':
        _stopped = true;
        _hidden = true;
        onBackground();
      case 'started':
        _stopped = false;
        if (_active) onVisible();
      case 'play':
      case 'pause':
        if (_active && !_stopped) onCommand(call.method == 'play');
    }
  }

  void lifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _hidden = false;
      _stopped = false;
      onVisible();
      if (fullSizeVisible) onFullSize?.call();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _hidden = true;
      if (!blocksAutoplay) onBackground();
    }
  }

  Future<void> playingChanged(bool playing) async {
    if (_disposed || !_active) return;
    try {
      await channel.invokeMethod<void>('playing', {
        'owner': _owner,
        'playing': playing,
      });
    } catch (_) {
      // Only the system's overlay button is affected.
    }
  }

  void dispose() {
    _disposed = true;
    _awaitingMode?.cancel();
    channel.setMethodCallHandler(null);
    if (_owner != 0) {
      unawaited(channel.invokeMethod<void>(
          'release', {'owner': _owner}).catchError((Object _) {}));
    }
    compact.dispose();
  }
}

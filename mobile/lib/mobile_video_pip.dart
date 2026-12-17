import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

/// Explicit, route-scoped permission to keep the current video running.
class MobileVideoPip {
  MobileVideoPip({
    required this.onBackground,
    required this.onVisible,
    required this.onCommand,
    this.channel = const MethodChannel('app.jellyfincinema/video_pip'),
  }) {
    channel.setMethodCallHandler(_event);
  }

  final MethodChannel channel;
  final VoidCallback onBackground, onVisible;
  final void Function(bool play) onCommand;
  static int _nextOwner = 0;
  final int _owner = ++_nextOwner;
  final compact = ValueNotifier(false);
  bool _requested = false, _active = false, _hidden = false, _disposed = false;
  bool _stopped = false;
  int _modeEpoch = 0;
  Timer? _awaitingMode;
  bool get blocksAutoplay => _requested || _active || _awaitingMode != null;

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
    if (_disposed || (call.arguments as Map?)?['owner'] != _owner) return;
    switch (call.method) {
      case 'mode':
        _modeEpoch++;
        _awaitingMode?.cancel();
        _awaitingMode = null;
        _active = (call.arguments as Map)['active'] == true;
        compact.value = _active;
        if (_active && !_stopped) onVisible();
      case 'stopped':
        _stopped = true;
        _hidden = true;
        onBackground();
      case 'started':
        _stopped = false;
        if (_active) {
          _hidden = false;
          onVisible();
        }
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
    compact.dispose();
  }
}

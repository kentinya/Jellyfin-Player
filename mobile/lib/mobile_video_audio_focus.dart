import 'package:flutter/services.dart';

enum MobileVideoAudioPause { denied, focusLost, outputDisconnected }

/// A lease for Android-managed focus of the libmpv branch only. Each request
/// owns its interruption token so a late callback cannot pause the new video.
class MobileVideoAudioFocus {
  MobileVideoAudioFocus({
    required this.onPaused,
    this.channel = const MethodChannel('app.jellyfincinema/video_audio_focus'),
  }) {
    _owners[channel.name] = this;
    channel.setMethodCallHandler(_event);
  }

  final MethodChannel channel;
  final void Function(MobileVideoAudioPause reason) onPaused;
  static final _owners = <String, MobileVideoAudioFocus>{};
  static int _nextToken = 0;
  int? _token;
  Future<bool>? _grant;
  bool _closed = false;
  void Function()? interrupt;

  Future<bool> acquire() {
    if (_closed) return Future.value(false);
    return _grant ??= _request(_token = ++_nextToken);
  }

  Future<bool> _request(int token) async {
    var granted = false;
    try {
      granted = await channel
              .invokeMethod<bool>('acquire', token)
              .timeout(const Duration(seconds: 2)) ==
          true;
    } catch (_) {
      // A broken bridge is not a successful focus request.
    }
    if (_token != token || _closed) return false;
    if (!granted) {
      await release();
      onPaused(MobileVideoAudioPause.denied);
    }
    return granted;
  }

  Future<void> _event(MethodCall call) async {
    final args = call.arguments;
    if (_closed ||
        call.method != 'interrupt' ||
        args is! Map ||
        args['token'] != _token ||
        _token == null) {
      return;
    }
    final reason = switch (args['reason']) {
      'focus' => MobileVideoAudioPause.focusLost,
      'noisy' => MobileVideoAudioPause.outputDisconnected,
      _ => null,
    };
    if (reason == null) return;
    interrupt?.call();
    onPaused(reason);
  }

  Future<void> release() async {
    final token = _token;
    _token = null;
    _grant = null;
    if (token == null) return;
    try {
      await channel
          .invokeMethod<void>('release', token)
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> dispose() async {
    _closed = true;
    interrupt = null;
    if (identical(_owners[channel.name], this)) {
      _owners.remove(channel.name);
      channel.setMethodCallHandler(null);
    }
    await release();
  }
}

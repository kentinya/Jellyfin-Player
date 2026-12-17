import 'dart:async';

/// A hidden activity isn't evidence that a decoder or display is unsupported.
/// Wait for the same route to become visible; leaving cancels any wait.
class MobilePlaybackVisibility {
  Completer<bool>? _waiting;
  bool _closed = false;
  int revision = 0;

  void hide() {
    if (_closed || _waiting != null) return;
    revision++;
    _waiting = Completer<bool>();
  }

  void show() {
    if (_closed) return;
    final pending = _waiting;
    _waiting = null;
    pending?.complete(true);
  }

  Future<bool> whenVisible() =>
      _waiting?.future ?? Future<bool>.value(!_closed);

  void close() {
    if (_closed) return;
    _closed = true;
    final pending = _waiting;
    _waiting = null;
    pending?.complete(false);
  }
}

import 'dart:async';

import 'video_tone_mapping.dart';
import 'video_tone_mapping_path.dart';

typedef VideoToneMappingSelection = ({
  VideoToneMapping choice,
  VideoToneMappingPath path,
});

class VideoToneMappingSnapshot {
  const VideoToneMappingSnapshot(this.path, this.actual, this.original);
  final VideoToneMappingPath path;
  final String? actual, original;

  List<VideoToneMapping> get choices =>
      actual == null ? const [] : path.choices;
  String get unavailableReason =>
      path.choices.isEmpty ? path.unavailableReason : '未能读取当前色调映射设置。';
  bool selected(VideoToneMapping choice) =>
      actual != null &&
      (choice == VideoToneMapping.original
          ? actual == original
          : actual != original && actual == choice.mpvValue);
}

/// One local override. Never changes the rendering target or startup default.
class VideoToneMappingSession {
  VideoToneMappingSession({
    required this.readPath,
    required this.read,
    required this.write,
  });

  static const property = 'options/tone-mapping';

  final Future<VideoToneMappingPath> Function() readPath;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  String? _original;
  VideoToneMapping? _override;
  Future<void> _pending = Future.value();
  Timer? _watch;
  bool get hasOverride => _override != null;

  Stream<VideoToneMappingSnapshot> updates({required bool Function() current}) {
    late final StreamController<VideoToneMappingSnapshot> stream;
    Timer? timer;
    var reading = false;
    Future<void> poll() async {
      if (!current()) {
        timer?.cancel();
        unawaited(stream.close());
      } else if (!reading) {
        reading = true;
        final state = await snapshot();
        reading = false;
        if (stream.hasListener && !stream.isClosed && current()) {
          stream.add(state);
        }
      }
    }

    stream = StreamController(
      onListen: () {
        timer = Timer.periodic(
            const Duration(seconds: 1), (_) => unawaited(poll()));
        unawaited(poll());
      },
      onCancel: () => timer?.cancel(),
    );
    return stream.stream;
  }

  void watchOverride({required bool Function() current}) {
    stopWatching();
    if (!hasOverride) return;
    var checking = false;
    _watch = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!hasOverride || !current()) {
        timer.cancel();
        return;
      }
      if (checking) return;
      checking = true;
      try {
        await reconcile(current: current);
      } finally {
        checking = false;
      }
    });
  }

  void stopWatching() => _watch?.cancel();

  // An open/fallback must not restore while a previous write is in flight.
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _pending.then((_) => action());
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<VideoToneMappingSnapshot> snapshot() async {
    var path = videoToneMappingUnavailable;
    try {
      path = await readPath();
      final actual = path.choices.isEmpty ? null : await _readSetting();
      return VideoToneMappingSnapshot(path, actual, _original ?? actual);
    } catch (_) {
      return VideoToneMappingSnapshot(path, null, null);
    }
  }

  Future<String?> _readSetting() async {
    final value = (await read(property)).trim();
    return value.isEmpty ||
            const {'n/a', 'unknown', 'unavailable', '(null)'}.contains(value)
        ? null
        : value;
  }

  Future<bool> select(VideoToneMapping choice, VideoToneMappingPath offered,
          {required bool Function() current}) =>
      _serial(() async {
        if (!current()) return false;
        final before = await snapshot();
        if (!current() ||
            before.path != offered ||
            !before.choices.contains(choice)) {
          return false;
        }
        if (choice == VideoToneMapping.original) return _restore();
        final actual = before.actual!;
        final value = choice.mpvValue!;
        if (value == actual) return true;
        _original ??= actual;
        _override = choice;
        try {
          await write(property, value);
          final after = await snapshot();
          if (current() &&
              after.actual == value &&
              after.path == offered &&
              after.choices.contains(choice)) {
            return true;
          }
        } catch (_) {
          // A failed write can still leave the engine changed; restore below.
        }
        await _restore();
        return false;
      });

  Future<bool> reconcile({required bool Function() current}) =>
      _serial(() async {
        final choice = _override;
        if (choice == null || !current()) return true;
        try {
          final path = await readPath();
          if (current() && !path.choices.contains(choice)) {
            return await _restore();
          }
        } catch (_) {
          // A transport error is not a confirmed path change.
        }
        return true;
      });

  Future<bool> reset() {
    stopWatching();
    return _serial(_restore);
  }

  Future<bool> _restore() async {
    final value = _original;
    if (value == null) return true;
    try {
      if (await _readSetting() != value) {
        await write(property, value);
        if (await _readSetting() != value) return false;
      }
      _original = null;
      _override = null;
      return true;
    } catch (_) {
      return false;
    }
  }
}

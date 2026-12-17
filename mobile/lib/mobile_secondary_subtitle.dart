import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_secondary_subtitle.dart';
import 'package:media_kit/media_kit.dart';

typedef ObserveMobileSubtitleCue = Future<void> Function(
    String property, Future<void> Function(String) listener);

class MobileSecondaryOptions {
  const MobileSecondaryOptions(this.tracks, this.activeId,
      {this.external = const [],
      this.activeExternal,
      this.localPicker = false,
      this.activeLocal});
  final List<ExternalSubtitle> external;
  final ExternalSubtitle? activeExternal;
  final bool localPicker;
  final String? activeLocal;
  final List<SubtitleTrack> tracks;
  final String activeId;
}

abstract class MobileSecondarySelector {
  Future<MobileSecondaryOptions?> options();
  Future<bool> select(String id);
  Future<bool> selectExternal(ExternalSubtitle subtitle) async => false;
  Future<bool> selectLocal() async => false;
}

/// libmpv decodes and times the text; Flutter draws it separately from the
/// existing primary subtitle, without enabling native subtitle rendering.
class MobileSecondarySubtitle extends MobileSecondarySelector {
  MobileSecondarySubtitle(
      {required this.current,
      required this.available,
      required this.read,
      required this.write,
      required this.observe,
      Stream<Duration>? positions}) {
    _positions = positions?.listen((_) => _checkVisibleCue());
  }

  static const cueProperty = 'secondary-sub-text';

  final bool Function() current;
  final List<SubtitleTrack> Function() available;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final ObserveMobileSubtitleCue observe;
  final text = ValueNotifier<String>('');
  int _revision = 0, _cueRevision = 0;
  StreamSubscription<Duration>? _positions;
  Timer? _cueTimer;
  bool _enabled = false, _disposed = false;
  Future<void>? _observer;
  bool get _eligible => !_disposed && current();

  @override
  Future<MobileSecondaryOptions?> options() async {
    if (!_eligible) return null;
    final main = (await read('sid')).trim();
    final selected = (await read(VideoSecondarySubtitle.property)).trim();
    if (!_eligible || (int.tryParse(main) ?? 0) <= 0) return null;
    return MobileSecondaryOptions(
      available()
          .where((track) => VideoSecondarySubtitle.supported(track, main))
          .toList(),
      selected,
    );
  }

  @override
  Future<bool> select(String id) async {
    final revision = ++_revision;
    bool valid() => _eligible && revision == _revision;
    if (!valid()) return false;
    final previous = _enabled;
    final main = (await read('sid')).trim();
    if (!valid() ||
        (id != 'no' &&
            !available().any((track) =>
                track.id == id &&
                VideoSecondarySubtitle.supported(track, main)))) {
      return false;
    }
    text.value = '';
    _enabled = false;
    if (id != 'no') {
      _observer ??= observe(cueProperty, (value) async {
        if (_eligible && _enabled) {
          ++_cueRevision;
          text.value = value.trim();
        }
      });
    }

    try {
      if (_observer != null) await _observer;
      if (!valid()) return false;
      final applied = await VideoSecondarySubtitle.apply(
        id,
        current: valid,
        read: read,
        write: write,
      );
      if (!valid()) return false;
      if (!applied) {
        if (previous || id != 'no') {
          await write(VideoSecondarySubtitle.localProperty, 'no');
        }
        return false;
      }
      _enabled = id != 'no';
      if (_enabled) await _readCue();
      return true;
    } catch (_) {
      if (valid()) {
        _enabled = false;
        text.value = '';
        if (previous || id != 'no') {
          try {
            await write(VideoSecondarySubtitle.localProperty, 'no');
          } catch (_) {
            // The player may have finished while the control was open.
          }
        }
      }
      rethrow;
    }
  }

  // MediaKit skips observation callbacks for native null values. Recheck
  // only while text is visible, to clear it when a cue ends or a seek lands
  // in a gap. New nonempty cues still arrive from mpv immediately.
  void _checkVisibleCue() {
    if (!_eligible || !_enabled || text.value.isEmpty || _cueTimer != null) {
      return;
    }
    _cueTimer = Timer(const Duration(milliseconds: 100), () {
      _cueTimer = null;
      unawaited(_readCue());
    });
  }

  Future<void> _readCue() async {
    if (!_eligible || !_enabled) return;
    final revision = _revision, cueRevision = _cueRevision;
    try {
      final cue = await read(cueProperty);
      if (_eligible &&
          _enabled &&
          revision == _revision &&
          cueRevision == _cueRevision) {
        text.value = cue.trim();
      }
    } catch (_) {
      if (_eligible &&
          _enabled &&
          revision == _revision &&
          cueRevision == _cueRevision) {
        text.value = '';
      }
    }
  }

  Future<void> resetBeforePrimaryChange() async {
    ++_revision;
    _cueTimer?.cancel();
    _cueTimer = null;
    final hadSelection = _enabled || _observer != null;
    _enabled = false;
    if (_disposed) return;
    text.value = '';
    if (!hadSelection || !_eligible) return;
    try {
      await write(VideoSecondarySubtitle.localProperty, 'no');
    } catch (_) {
      // The primary subtitle selector must remain usable independently.
    }
  }

  void dispose() {
    _disposed = true;
    _enabled = false;
    ++_revision;
    _cueTimer?.cancel();
    unawaited(_positions?.cancel());
    // The NativePlayer releases its one property observer on route disposal.
    text.dispose();
  }
}

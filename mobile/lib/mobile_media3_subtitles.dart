import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_dolby_engine.dart';
import 'mobile_secondary_subtitle.dart';

String? media3SubtitleFormat(Uri uri) {
  final path = uri.path.toLowerCase();
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  final ext = path.substring(dot + 1);
  return const {'srt', 'ass', 'ssa', 'vtt', 'webvtt'}.contains(ext)
      ? ext
      : null;
}

/// Slot-scoped user selections for the Media3 playback session. Jellyfin
/// downloads are still validated by the authenticated API client. Only the
/// subtitle bytes reach the native player, never a URL or credentials.
class MobileMedia3Subtitles extends MobileSecondarySelector {
  MobileMedia3Subtitles({
    required this.engine,
    required this.current,
    required this.available,
    required this.primaryExternal,
    required this.download,
  });

  final MobileDolbyEngine engine;
  final bool Function() current;
  final List<ExternalSubtitle> Function() available;
  final ExternalSubtitle? Function() primaryExternal;
  final Future<String> Function(ExternalSubtitle) download;
  ExternalSubtitle? _external;
  String? primaryLocal, _secondaryLocal;
  int _revision = 0, _primaryRevision = 0;
  static const _picker = MethodChannel('app.jellyfincinema/subtitle_picker');

  @override
  Future<MobileSecondaryOptions?> options() async {
    if (!current()) return null;
    final primary = engine.state.track.subtitle.id;
    return MobileSecondaryOptions(
      engine.state.tracks.subtitle
          .where((t) =>
              t.id != primary && engine.secondarySubtitleIds.contains(t.id))
          .toList(),
      _external != null ? 'no' : engine.secondarySubtitleId,
      external: available()
          .where((subtitle) => subtitle.uri != primaryExternal()?.uri)
          .toList(),
      activeExternal: _external,
      localPicker: true,
      activeLocal: _secondaryLocal,
    );
  }

  @override
  Future<bool> select(String id) async {
    final revision = ++_revision;
    if (!current() ||
        (id != 'no' &&
            (!engine.secondarySubtitleIds.contains(id) ||
                id == engine.state.track.subtitle.id))) {
      return false;
    }
    await engine.setSecondarySubtitle(id);
    if (!current() || revision != _revision) return false;
    _external = null;
    _secondaryLocal = null;
    return true;
  }

  @override
  Future<bool> selectExternal(ExternalSubtitle subtitle) async {
    final revision = ++_revision;
    final format = media3SubtitleFormat(subtitle.uri);
    bool valid() =>
        current() &&
        revision == _revision &&
        subtitle.uri != primaryExternal()?.uri &&
        available().any((item) => item.uri == subtitle.uri);
    if (format == null || !valid()) return false;
    final text = await download(subtitle);
    if (!valid()) return false;
    final done =
        await engine.setExternalSubtitle(text, format, secondary: true);
    if (!done || !valid()) return false;
    _external = subtitle;
    _secondaryLocal = null;
    return true;
  }

  void clearPrimaryLocal() {
    _primaryRevision++;
    primaryLocal = null;
  }

  @override
  Future<bool> selectLocal() => pickLocal(secondary: true);

  Future<bool> pickLocal({required bool secondary}) async {
    final revision = secondary ? ++_revision : ++_primaryRevision;
    bool valid() =>
        current() && revision == (secondary ? _revision : _primaryRevision);
    if (!valid()) return false;
    final file = await _picker.invokeMapMethod<String, Object?>('pick');
    if (!valid() || file == null) return false;
    final name = file['name'];
    final format = file['format'];
    final bytes = file['data'];
    if (name is! String || format is! String || bytes is! Uint8List) {
      return false;
    }
    final applied = await engine.setExternalSubtitleBytes(bytes, format,
        secondary: secondary);
    if (!applied || !valid()) return false;
    if (secondary) {
      _external = null;
      _secondaryLocal = name;
    } else {
      primaryLocal = name;
    }
    return true;
  }

  Future<bool> applyPrimary(ExternalSubtitle subtitle, String text) async {
    final format = media3SubtitleFormat(subtitle.uri);
    if (!current() || format == null) return false;
    final revision = ++_primaryRevision;
    final applied =
        await engine.setExternalSubtitle(text, format, secondary: false);
    if (!applied || !current() || revision != _primaryRevision) return false;
    primaryLocal = null;
    if (_external?.uri == subtitle.uri) {
      await select('no');
    }
    return applied && current();
  }
}

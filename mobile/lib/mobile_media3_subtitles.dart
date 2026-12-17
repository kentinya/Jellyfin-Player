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
  int _revision = 0;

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
    return true;
  }

  Future<bool> applyPrimary(ExternalSubtitle subtitle, String text) async {
    final format = media3SubtitleFormat(subtitle.uri);
    if (!current() || format == null) return false;
    final applied =
        await engine.setExternalSubtitle(text, format, secondary: false);
    if (applied && current() && _external?.uri == subtitle.uri) {
      await select('no');
    }
    return applied && current();
  }
}

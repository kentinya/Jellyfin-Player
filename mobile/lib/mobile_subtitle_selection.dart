import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

/// Serializes user intent rather than subtitle downloads. A late download
/// must not turn subtitles back on after the user picked another option.
class MobileSubtitleSelection {
  MobileSubtitleSelection({
    required this.apply,
    required this.isCurrent,
    this.applyExternal,
  });

  final Future<void> Function(SubtitleTrack) apply;
  final bool Function() isCurrent;
  final Future<bool> Function(ExternalSubtitle, String)? applyExternal;
  int _generation = 0;
  ExternalSubtitle? external;

  Future<void> useEmbedded(SubtitleTrack track) async {
    final generation = ++_generation;
    if (!isCurrent()) return;
    await apply(track);
    if (isCurrent() && generation == _generation) external = null;
  }

  Future<void> useLocal(Future<bool> Function() pick) async {
    final generation = ++_generation;
    if (!isCurrent()) return;
    if (await pick() && isCurrent() && generation == _generation) {
      external = null;
    }
  }

  Future<void> useServer(
    ExternalSubtitle subtitle,
    Future<String> Function(ExternalSubtitle) download,
  ) async {
    final generation = ++_generation;
    if (!isCurrent()) return;
    final text = await download(subtitle);
    if (!isCurrent() || generation != _generation) return;
    if (text.trim().isEmpty) {
      throw const FormatException('字幕内容为空');
    }
    if (applyExternal case final externalHandler?) {
      if (!await externalHandler(subtitle, text)) return;
    } else {
      await apply(SubtitleTrack.data(text, title: subtitle.label));
    }
    if (isCurrent() && generation == _generation) external = subtitle;
  }
}

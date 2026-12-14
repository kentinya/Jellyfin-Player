import 'package:media_kit/media_kit.dart';

abstract final class VideoSecondarySubtitle {
  static const property = 'secondary-sid';
  static const localProperty = 'file-local-options/secondary-sid';
  static const _textCodecs = {
    'ass',
    'ssa',
    'subrip',
    'srt',
    'webvtt',
    'mov_text',
    'text',
    'ttml',
  };

  static bool supported(SubtitleTrack track, String main) {
    final trackId = int.tryParse(track.id);
    return trackId != null &&
        trackId > 0 &&
        track.id != main &&
        !track.uri &&
        !track.data &&
        _textCodecs.contains(track.codec?.toLowerCase());
  }

  static Future<bool> apply(
    String id, {
    required bool Function() current,
    required Future<String> Function(String) read,
    required Future<void> Function(String, String) write,
  }) async {
    if (!current() || (id != 'no' && (int.tryParse(id) ?? 0) <= 0)) {
      return false;
    }
    final main = (await read('sid')).trim();
    if (!current() ||
        main.isEmpty ||
        (id != 'no' && (id == main || (int.tryParse(main) ?? 0) <= 0))) {
      return false;
    }
    await write(localProperty, id);
    if (!current()) return false;
    final second = (await read(property)).trim();
    if (!current()) return false;
    final after = (await read('sid')).trim();
    return current() && second == id && after == main;
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:media_kit/media_kit.dart';

abstract final class MobileEpisodeAutoplay {
  static const countdown = 8;

  static Timer startCountdown({
    required bool Function() current,
    required ValueChanged<int> tick,
    required VoidCallback cancelled,
    required VoidCallback finished,
  }) {
    var seconds = countdown;
    return Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!current()) {
        timer.cancel();
        cancelled();
      } else if (--seconds == 0) {
        timer.cancel();
        finished();
      } else {
        tick(seconds);
      }
    });
  }

  static bool atNaturalEnd({
    required bool completed,
    required bool healthy,
    required Duration position,
    required Duration duration,
  }) {
    if (!completed ||
        !healthy ||
        duration <= Duration.zero ||
        position <= Duration.zero) {
      return false;
    }
    final tolerance = (duration.inMilliseconds * .04).round().clamp(150, 2000);
    return (duration - position).abs() <= Duration(milliseconds: tolerance);
  }

  static JellyfinItem? next(
      JellyfinItem current, Iterable<JellyfinItem> episodes) {
    final series = current.seriesId;
    if (series == null ||
        series.isEmpty ||
        (current.parentIndexNumber ?? 0) <= 0 ||
        (current.indexNumber ?? 0) <= 0) {
      return null;
    }
    final ordered = sortEpisodes(episodes.where((item) =>
        item.type == 'Episode' &&
        (item.seriesId == null || item.seriesId == series) &&
        (item.parentIndexNumber ?? 0) > 0 &&
        (item.indexNumber ?? 0) > 0));
    final i = ordered.indexWhere((item) => item.id == current.id);
    if (i < 0) return null;
    // Do not autoplay a duplicate edition of the same numbered episode.
    final following = ordered
        .skip(i + 1)
        .where((item) =>
            item.parentIndexNumber != current.parentIndexNumber ||
            item.indexNumber != current.indexNumber)
        .toList();
    if (following.isEmpty) return null;
    final next = following.first;
    if (following.length > 1 &&
        following[1].parentIndexNumber == next.parentIndexNumber &&
        following[1].indexNumber == next.indexNumber) {
      return null;
    }
    return next;
  }
}

/// Explicit choices from the current in-memory series session. Not saved,
/// and media_kit track IDs are never copied between different files.
class MobileEpisodeTracks {
  const MobileEpisodeTracks._(this._audio, this._subtitle, this.subtitleOff);
  const MobileEpisodeTracks() : this._(null, null, false);
  final _LanguageChoice? _audio, _subtitle;
  final bool subtitleOff;
  bool get empty => _audio == null && _subtitle == null && !subtitleOff;

  MobileEpisodeTracks withAudio(AudioTrack track) => MobileEpisodeTracks._(
        isRealTrack(track.id) && !track.uri
            ? _LanguageChoice.from(track.language, track.title)
            : null,
        _subtitle,
        subtitleOff,
      );

  MobileEpisodeTracks withSubtitle(SubtitleTrack track) =>
      MobileEpisodeTracks._(
        _audio,
        isRealTrack(track.id) && !track.uri && !track.data
            ? _LanguageChoice.from(track.language, track.title)
            : null,
        track.id == 'no',
      );

  AudioTrack? audio(Tracks tracks) => _audio?.match(
        tracks.audio.where((t) => isRealTrack(t.id) && !t.uri),
        language: (t) => t.language,
        title: (t) => t.title,
      );

  SubtitleTrack? subtitle(Tracks tracks) => subtitleOff
      ? SubtitleTrack.no()
      : _subtitle?.match(
          tracks.subtitle.where((t) => isRealTrack(t.id) && !t.uri && !t.data),
          language: (t) => t.language,
          title: (t) => t.title,
        );
}

class _LanguageChoice {
  const _LanguageChoice(this.language, this.title);
  final String language;
  final String? title;

  static String? _normalized(String? value) =>
      localizedLanguage(value)?.trim().toLowerCase();

  static _LanguageChoice? from(String? language, String? title) {
    final code = _normalized(language);
    return code == null
        ? null
        : _LanguageChoice(code, title?.trim().toLowerCase());
  }

  static bool _commentary(String? title) =>
      RegExp(r'commentary|导演评论|导评|评论音轨', caseSensitive: false)
          .hasMatch(title ?? '');

  T? match<T>(
    Iterable<T> options, {
    required String? Function(T) language,
    required String? Function(T) title,
  }) {
    final matching = options
        .where((track) =>
            _normalized(language(track)) == this.language &&
            _commentary(title(track)) == _commentary(this.title))
        .toList();
    if (matching.length == 1) return matching.single;
    if (this.title?.isNotEmpty == true) {
      final exact = matching
          .where((track) => title(track)?.trim().toLowerCase() == this.title)
          .toList();
      if (exact.length == 1) return exact.single;
    }
    return null; // Ambiguous main/commentary/forced options: keep file default.
  }
}

class MobileNextEpisodeOverlay extends StatelessWidget {
  const MobileNextEpisodeOverlay({
    super.key,
    required this.next,
    required this.seconds,
    required this.playNow,
    required this.cancel,
  });
  final JellyfinItem next;
  final int seconds;
  final VoidCallback playNow, cancel;

  @override
  Widget build(BuildContext context) => SafeArea(
        minimum: const EdgeInsets.all(14),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 310),
            child: Material(
              color: const Color(0xf2141a23),
              borderRadius: BorderRadius.circular(15),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 11, 10, 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('下一集 · ${seconds}s',
                        style: const TextStyle(
                            color: Color(0xff9adcf0),
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(next.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white)),
                    Text(next.subtitle,
                        style: const TextStyle(
                            color: Color(0xffc7cfda), fontSize: 12)),
                    Wrap(
                      spacing: 6,
                      children: [
                        TextButton(
                            onPressed: cancel, child: const Text('取消连播')),
                        FilledButton(
                            onPressed: playNow, child: const Text('立即播放')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

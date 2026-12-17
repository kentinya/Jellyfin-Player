import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_episode_autoplay.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

JellyfinItem _ep(String id, int season, int episode,
        {String series = 'series'}) =>
    JellyfinItem(
        id: id,
        name: id,
        type: 'Episode',
        seriesId: series,
        parentIndexNumber: season,
        indexNumber: episode);

void main() {
  test(
      'only EOF near the known end on a healthy video can lead into next episode',
      () {
    const duration = Duration(minutes: 42);
    bool eligible(Duration position,
            {bool completed = true, bool healthy = true}) =>
        MobileEpisodeAutoplay.atNaturalEnd(
            completed: completed,
            healthy: healthy,
            position: position,
            duration: duration);
    const end = Duration(minutes: 42);
    expect(eligible(end), isTrue);
    expect(eligible(const Duration(minutes: 41, seconds: 59)), isTrue);
    expect(eligible(const Duration(minutes: 9)), isFalse);
    expect(eligible(end, completed: false), isFalse);
    expect(eligible(end, healthy: false), isFalse);
    expect(
        MobileEpisodeAutoplay.atNaturalEnd(
            completed: true,
            healthy: true,
            position: end,
            duration: Duration.zero),
        isFalse);
  });

  test(
      'chooses next positive season/episode, skips specials and unrelated shows',
      () {
    final current = _ep('current', 1, 10);
    final episodes = [
      _ep('s2e2', 2, 2),
      _ep('special', 0, 3),
      _ep('wrong show', 1, 11, series: 'other'),
      _ep('duplicate current', 1, 10),
      current,
      _ep('s2e1', 2, 1),
    ];
    expect(MobileEpisodeAutoplay.next(current, episodes)?.id, 's2e1');
    expect(MobileEpisodeAutoplay.next(_ep('s2e2', 2, 2), episodes), isNull);
    expect(MobileEpisodeAutoplay.next(_ep('special', 0, 3), episodes), isNull);
  });

  test('ambiguous duplicates of the next episode do not silently autoplay', () {
    final current = _ep('current', 1, 1);
    expect(
        MobileEpisodeAutoplay.next(current, [
          current,
          _ep('edit a', 1, 2),
          _ep('edit b', 1, 2),
        ]),
        isNull);
  });

  test(
      'language aliases survive new track numbers and missing languages keep defaults',
      () {
    final remembered = const MobileEpisodeTracks()
        .withAudio(const AudioTrack('7', 'Japanese', 'jpn'))
        .withSubtitle(const SubtitleTrack('6', null, 'en-US'));
    const next = Tracks(
      audio: [
        AudioTrack('7', 'French', 'fra'),
        AudioTrack('2', null, 'ja'),
      ],
      subtitle: [
        SubtitleTrack('1', null, 'eng'),
        SubtitleTrack('6', null, 'chs'),
      ],
    );
    expect(remembered.audio(next)?.id, '2');
    expect(remembered.subtitle(next)?.id, '1');
    expect(remembered.audio(const Tracks()), isNull);
    expect(remembered.subtitle(const Tracks()), isNull);
  });

  test(
      'ambiguous same-language tracks use the file default, explicit off carries',
      () {
    final remembered = const MobileEpisodeTracks()
        .withAudio(const AudioTrack('9', null, 'eng'))
        .withSubtitle(SubtitleTrack.no());
    const next = Tracks(audio: [
      AudioTrack('1', 'Stereo', 'en'),
      AudioTrack('4', 'Surround', 'english'),
      AudioTrack('2', 'Director commentary', 'eng'),
    ]);
    expect(remembered.audio(next), isNull);
    final titled =
        remembered.withAudio(const AudioTrack('8', 'Surround', 'eng'));
    expect(titled.audio(next)?.id, '4');
    expect(remembered.subtitle(next)?.id, 'no');
    expect(
        remembered.withSubtitle(SubtitleTrack.auto()).subtitle(next), isNull);
    final external = remembered.withSubtitle(
        SubtitleTrack.uri('https://example.test/one', language: 'eng'));
    expect(external.subtitle(next), isNull);
    expect(
        remembered.audio(const Tracks(
            audio: [AudioTrack('4', 'Director commentary', 'eng')])),
        isNull);
  });

  test(
      'i18n script precision never silently replaces Traditional with Simplified',
      () {
    final saved = const MobileEpisodeTracks()
        .withSubtitle(const SubtitleTrack('4', null, 'zh-Hant'));
    expect(
        saved.subtitle(
            const Tracks(subtitle: [SubtitleTrack('1', null, 'zh-Hans')])),
        isNull);
    expect(
        saved
            .subtitle(
                const Tracks(subtitle: [SubtitleTrack('9', null, 'zh-TW')]))
            ?.id,
        '9');
  });

  testWidgets(
      'countdown advances only once after eight seconds and can be cancelled',
      (tester) async {
    final ticks = <int>[];
    var finished = 0, invalidated = 0;
    var current = true;
    final cancelled = MobileEpisodeAutoplay.startCountdown(
      current: () => current,
      tick: ticks.add,
      cancelled: () => invalidated++,
      finished: () => finished++,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, [7]);
    cancelled.cancel();
    await tester.pump(const Duration(seconds: 9));
    expect(finished, 0);
    MobileEpisodeAutoplay.startCountdown(
      current: () => current,
      tick: ticks.add,
      cancelled: () => invalidated++,
      finished: () => finished++,
    );
    current = false;
    await tester.pump(const Duration(seconds: 1));
    expect(invalidated, 1);
    expect(finished, 0);
    current = true;
    MobileEpisodeAutoplay.startCountdown(
      current: () => current,
      tick: ticks.add,
      cancelled: () => invalidated++,
      finished: () => finished++,
    );
    await tester.pump(const Duration(seconds: 7));
    expect(ticks.last, 1);
    expect(finished, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(finished, 1);
  });

  testWidgets('overlay offers separate cancel and play-now actions',
      (tester) async {
    var cancelled = 0, advanced = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MobileNextEpisodeOverlay(
        next: _ep('Next episode', 1, 2),
        seconds: 8,
        playNow: () => advanced++,
        cancel: () => cancelled++,
      )),
    ));
    expect(find.text('下一集 · 8s'), findsOneWidget);
    await tester.tap(find.text('取消连播'));
    expect(cancelled, 1);
    expect(advanced, 0);
    await tester.tap(find.text('立即播放'));
    expect(advanced, 1);
  });
}

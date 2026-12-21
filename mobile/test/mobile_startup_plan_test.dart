import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_failure.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_plan.dart';

const media3 = MobileStartupPlayer.media3;
const mpv = MobileStartupPlayer.mpv;
const decode = MobileStartupFailure.decoderOrNoFrame;

typedef Route = (MobileStartupPlayer, bool);

void main() {
  test('only video decoding and missing Dolby metadata justify software', () {
    expect(MobileStartupFailure.values.where(softwareMayHelp), [
      decode,
      MobileStartupFailure.noDolbyMetadata,
    ]);
  });

  for (final (name, choice, quality, available, first, expected, retries) in [
    (
      'no Media3 candidate',
      MobileDecoderChoice.auto,
      false,
      {(mpv, false), (mpv, true)},
      decode,
      [(mpv, false), (mpv, true)],
      1,
    ),
    (
      'confirmed read error ends immediately',
      MobileDecoderChoice.auto,
      false,
      <Route>{},
      MobileStartupFailure.readError,
      [(media3, false)],
      0,
    ),
    (
      'page left ends immediately',
      MobileDecoderChoice.auto,
      false,
      <Route>{},
      MobileStartupFailure.pageLeft,
      [(media3, false)],
      0,
    ),
    (
      'Media3 changes decoder before handing over to libmpv, four attempts maximum',
      MobileDecoderChoice.auto,
      false,
      <Route>{},
      decode,
      [(media3, false), (media3, true), (mpv, false), (mpv, true)],
      2,
    ),
    for (final failure in [
      MobileStartupFailure.surfaceUnavailable,
      MobileStartupFailure.outputChainUnavailable,
      MobileStartupFailure.notPresented,
      MobileStartupFailure.containerInvalid,
      MobileStartupFailure.audioFailed,
    ])
      (
        'Media3 ${failure.name} skips software',
        MobileDecoderChoice.auto,
        false,
        <Route>{},
        failure,
        [(media3, false), (mpv, false), (mpv, true)],
        1,
      ),
    (
      'missing Dolby color data can retry software',
      MobileDecoderChoice.auto,
      false,
      <Route>{},
      MobileStartupFailure.noDolbyMetadata,
      [(media3, false), (media3, true), (mpv, false), (mpv, true)],
      2,
    ),
    (
      'picture processing uses libmpv only',
      MobileDecoderChoice.auto,
      true,
      <Route>{},
      decode,
      [(mpv, false), (mpv, true)],
      1,
    ),
    (
      'libmpv does not retry when its old render window cannot close',
      MobileDecoderChoice.auto,
      true,
      <Route>{},
      MobileStartupFailure.surfaceUnavailable,
      [(mpv, false)],
      0,
    ),
    (
      'explicit hard mode hands over to libmpv hard decoding',
      MobileDecoderChoice.hardware,
      false,
      <Route>{},
      decode,
      [(media3, false), (mpv, false)],
      0,
    ),
    (
      'explicit soft mode tries only software',
      MobileDecoderChoice.software,
      false,
      <Route>{},
      decode,
      [(media3, true), (mpv, true)],
      0,
    ),
    (
      'no hardware candidate starts in software',
      MobileDecoderChoice.auto,
      false,
      {(media3, true), (mpv, true)},
      decode,
      [(media3, true), (mpv, true)],
      0,
    ),
  ]) {
    test(name, () async {
      var calls = 0;
      var notices = 0;
      final plan = MobileStartupPlan<Route>(
        choice: choice,
        pictureProcessing: quality,
        current: () => true,
        select: (player, software) async {
          final route = (player, software);
          return available.isEmpty || available.contains(route) ? route : null;
        },
        start: (player, software, output) async {
          expect(output, (player, software));
          return (kind: calls++ == 0 ? first : decode, message: '起播失败');
        },
        onSoftwareRetry: () => notices++,
      );
      expect(await plan.run(), isNotNull);
      expect(await plan.run(), isNotNull);
      expect(plan.attempts.map((a) => (a.player, a.software)), expected);
      expect(notices, retries);
    });
  }

  test('page leaving during a selection prevents the player from opening',
      () async {
    var current = true;
    final plan = MobileStartupPlan<bool>(
      choice: MobileDecoderChoice.auto,
      pictureProcessing: false,
      current: () => current,
      select: (_, __) async {
        current = false;
        return true;
      },
      start: (_, __, ___) async => fail('a closed page must not open a player'),
      onSoftwareRetry: () => fail('a closed page must not retry'),
    );
    expect((await plan.run())?.kind, MobileStartupFailure.pageLeft);
    expect(plan.attempts, isEmpty);
  });

  test('failure text reports all attempted players in order', () async {
    final plan = MobileStartupPlan<bool>(
      choice: MobileDecoderChoice.auto,
      pictureProcessing: false,
      current: () => true,
      select: (_, software) async => software ? null : true,
      start: (player, _, __) async => (kind: decode, message: player.label),
      onSoftwareRetry: () => fail('no available software decoder'),
    );
    final failure = await plan.run();
    expect(plan.describeFailure(failure!),
        '1. Media3 硬解 — Media3\n2. libmpv 硬解 — libmpv');
  });

  test('a confirmed read failure is recorded even if the page also leaves',
      () async {
    var current = true;
    const issue = (kind: MobileStartupFailure.readError, message: '读取失败');
    final plan = MobileStartupPlan<bool>(
      choice: MobileDecoderChoice.auto,
      pictureProcessing: false,
      current: () => current,
      select: (player, software) async => true,
      start: (player, software, output) async {
        current = false;
        return issue;
      },
      onSoftwareRetry: () => fail('no retry after confirmed read failure'),
    );
    expect(await plan.run(), issue);
    expect(plan.attempts, hasLength(1));
  });
}

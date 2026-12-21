import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_recovery.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_plan.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('runtime recovery leaves successful startup attempts unchanged', () async {
    final plan = MobileStartupPlan<bool>(
      choice: MobileDecoderChoice.auto,
      pictureProcessing: false,
      current: () => true,
      select: (player, software) async => true,
      start: (player, software, output) async => null,
      onSoftwareRetry: () => fail('successful startup needs no retry'),
    );
    expect(await plan.run(), isNull);
    final attempts = plan.attempts;
    final recovery = MobilePlaybackRecovery();
    expect(recovery.observeRuntimeError('MediaCodec hardware decoder failed'), isFalse);
    recovery.decodedFrame();
    expect(recovery.observeRuntimeError('MediaCodec hardware decoder failed'), isTrue);
    expect(recovery.takeRetry(), isTrue);
    expect(recovery.takeRetry(), isFalse);
    expect(plan.attempts, attempts);
  });

  test(
      'reopens the identical direct URI, edition and resume point if software applies',
      () async {
    const resume = Duration(seconds: 92);
    const item = JellyfinItem(id: 'media', name: 'movie', type: 'Movie');
    final plan = PlaybackPlan(
      item: item,
      mediaSourceId: 'original-edi',
      supportsDirectPlay: true,
      directUrl: Uri.parse(
          'https://example.test/Videos/media/stream?static=true&mediaSourceId=original-edi'),
    );
    final source = selectMobileSource([plan],
        mode: MobileSourceMode.originalOnly, resumeAt: resume);
    final calls = <String>[];
    final started = await MobilePlaybackRecovery.restartSameOriginal(
      source: source,
      stillCurrent: () => true,
      stop: () async => calls.add('stop'),
      selectSoftwareAndReadBack: () async {
        calls.add('select software');
        return true;
      },
      reopen: (same) async {
        calls.add('reopen');
        expect(identical(same, source), isTrue);
        expect(same.url, plan.directUrl);
        expect(same.engineStart, resume);
        expect(same.serverPath, isFalse);
      },
    );
    expect(started, isTrue);
    expect(calls, ['stop', 'select software', 'reopen']);
  });

  test('no reopen if the option was rejected or the user left during stop',
      () async {
    var current = true;
    final calls = <String>[];
    Future<bool> start({required bool leaves}) =>
        MobilePlaybackRecovery.restartSameOriginal(
          source: 'original',
          stillCurrent: () => current,
          stop: () async {
            calls.add('stop');
            if (leaves) current = false;
          },
          selectSoftwareAndReadBack: () async {
            calls.add('read back false');
            return false;
          },
          reopen: (_) async => fail('must not reopen'),
        );
    expect(await start(leaves: false), isFalse);
    expect(await start(leaves: true), isFalse);
    expect(calls, ['stop', 'read back false', 'stop']);
  });
}

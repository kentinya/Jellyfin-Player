import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_startup_recovery.dart';
import 'package:jellyfin_cinema_mobile/mobile_source_policy.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

bool _hardware(MobileStartupRecovery recovery) => recovery.observeLog(
      prefix: 'ffmpeg/video/hevc_mediacodec',
      level: 'error',
      text: 'Failed to configure MediaCodec decoder',
    );

void main() {
  test('hardware failures cause at most one retry per original opening', () {
    final recovery = MobileStartupRecovery();
    expect(_hardware(recovery), isTrue);
    expect(_hardware(recovery), isFalse);
    expect(recovery.takeRetry(), isTrue);
    expect(recovery.attempted, isTrue);
    expect(recovery.takeRetry(), isFalse);
    expect(_hardware(recovery), isFalse);
  });

  test('gives built-in fallback priority once actual decoder frames appear',
      () {
    final recovery = MobileStartupRecovery();
    expect(_hardware(recovery), isTrue);
    recovery.decodedFrame();
    expect(recovery.pending, isFalse);
    expect(recovery.takeRetry(), isFalse);
    expect(_hardware(recovery), isFalse);
  });

  test(
      'auth, network, generic video errors and audio failures do not switch decoder',
      () {
    final recovery = MobileStartupRecovery();
    for (final (prefix, message) in [
      ('ffmpeg/video', 'HTTP error 401 Unauthorized'),
      ('vd', 'TLS handshake error'),
      ('vd', 'Error while decoding frame'),
      ('ffmpeg/audio/aac', 'Failed to initialize hardware decoder'),
      ('cplayer', 'Failed to start MediaCodec'),
      (
        'ffmpeg/video/hevc',
        'no data at https://mediacodec.example Stream error'
      ),
      ('ffmpeg/video/hevc', 'using MediaCodec hardware decoding'),
    ]) {
      expect(recovery.observeLog(prefix: prefix, level: 'error', text: message),
          isFalse,
          reason: message);
    }
    expect(recovery.pending, isFalse);
  });

  test('leaving before a retry cancels the pending action', () {
    final recovery = MobileStartupRecovery();
    expect(_hardware(recovery), isTrue);
    recovery.cancelPending();
    expect(recovery.takeRetry(), isFalse);
    expect(recovery.attempted, isFalse);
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
    final started = await MobileStartupRecovery.restartSameOriginal(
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
        MobileStartupRecovery.restartSameOriginal(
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

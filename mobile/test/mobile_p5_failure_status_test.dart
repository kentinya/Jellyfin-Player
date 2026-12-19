import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_p5_failure_status.dart';

void main() {
  test('includes the four live values and the last mpv error', () async {
    final values = {
      'hwdec-current': 'mediacodec-copy',
      'core-idle': 'yes',
      'paused-for-cache': 'no',
      'demuxer-cache-time': '12.250',
    };
    final status = await MobileP5FailureStatus.capture(
      read: (key) async => values[key]!,
      lastError: () => '[ffmpeg/video] MediaCodec configure failed',
    );
    expect(status.appendTo('播放失败'), contains('hwdec-current: mediacodec-copy'));
    expect(status.appendTo('播放失败'), contains('core-idle: yes'));
    expect(status.appendTo('播放失败'), contains('paused-for-cache: no'));
    expect(status.appendTo('播放失败'), contains('demuxer-cache-time: 12.250 s'));
    expect(status.appendTo('播放失败'), contains('MediaCodec configure failed'));
  });

  test('an unavailable property does not erase the other live values', () async {
    final status = await MobileP5FailureStatus.capture(
      read: (key) async {
        if (key == 'core-idle') throw StateError('not available');
        if (key == 'hwdec-current') return 'no';
        if (key == 'paused-for-cache') return 'yes';
        return '0';
      },
      lastError: () => null,
    );
    expect(status.coreIdle, '—');
    expect(status.hwdec, 'no');
    expect(status.pausedForCache, 'yes');
    expect(status.cacheTime, '0 s');
    expect(status.appendTo('err'), contains('无错误日志'));
  });

  test('filters non-errors and redacts URL and credentials', () {
    expect(
      MobileP5FailureStatus.errorLine(level: 'warn', prefix: 'ao', text: 'warn'),
      isNull,
    );
    expect(
      MobileP5FailureStatus.errorLine(
        level: 'error',
        prefix: 'lavf',
        text: 'Could not open https://example.test/jellyfin/video',
      ),
      '[lavf] Could not open [地址已隐藏]',
    );
    expect(
      MobileP5FailureStatus.errorLine(
        level: 'fatal',
        prefix: 'lavf',
        text: 'Authorization: Bearer private-value',
      ),
      '[lavf] [含凭据的错误已隐藏]',
    );
  });
}

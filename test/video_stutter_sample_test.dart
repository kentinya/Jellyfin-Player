import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/video_stutter_sample.dart';

PlaybackProbe sample(String render, String decoder, {String seeking = 'no'}) =>
    PlaybackProbe({
      'frame-drop-count': render,
      'decoder-frame-drop-count': decoder,
      'seeking': seeking,
    });

void main() {
  test('only explicit cache wait shows percentage', () {
    expect(
      const VideoStutterSample(PlaybackProbe({
        'paused-for-cache': 'yes',
        'cache-buffering-state': '0',
      })).cacheStatus,
      '正在等待缓冲 · 0%',
    );
    expect(
      const VideoStutterSample(PlaybackProbe({
        'paused-for-cache': 'no',
        'cache-buffering-state': '42',
      })).cacheStatus,
      '未因缓存暂停',
    );
    expect(
      const VideoStutterSample(PlaybackProbe({
        'cache-buffering-state': '42',
      })).cacheStatus,
      '未确认',
    );
  });

  test('tracks independent differences, including zero', () {
    final stutter = VideoStutterSample(
      sample('15', '2'),
      previous: sample('12', '2'),
    );
    expect(stutter.renderDrops, 3);
    expect(stutter.decoderDrops, 0);
  });

  test('does not guess from first sample, reset, seek or missing data', () {
    expect(VideoStutterSample(sample('15', '2')).renderDrops, isNull);
    final reset = VideoStutterSample(
      sample('1', ''),
      previous: sample('12', '2'),
    );
    expect(reset.renderDrops, isNull);
    expect(reset.decoderDrops, isNull);
    expect(
      VideoStutterSample(sample('15', '2'),
              previous: sample('12', '2', seeking: 'yes'))
          .renderDrops,
      isNull,
    );
  });
}

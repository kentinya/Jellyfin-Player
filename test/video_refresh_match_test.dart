import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/video_refresh_match.dart';

String match(String fps, String hz, {String speed = '1', String? estimate}) =>
    VideoRefreshMatch.describe(PlaybackProbe({
      'container-fps': fps,
      'display-fps': hz,
      'speed': speed,
      if (estimate != null) 'estimated-vf-fps': estimate,
    }));

void main() {
  test('distinguishes 24/120, 23.976/119.88 and 23.976/120', () {
    expect(match('24', '120'), '5× 整数倍匹配');
    expect(match('23.976', '119.88'), '5× 整数倍匹配');
    expect(match('23.976', '120'), '接近 5×（非精确匹配）');
  });

  test('distinguishes same-family 3:2 and other non-integer ratios', () {
    expect(match('24', '60'), contains('接近 3:2 节奏'));
    expect(match('23.976', '59.94'), contains('接近 3:2 节奏'));
    expect(match('25', '60'), '非整数倍（约 2.400×）');
  });

  test('factors in playback speed and detects insufficient refresh', () {
    expect(match('24', '60', speed: '1.25'), '2× 整数倍匹配');
    expect(match('60', '24'), startsWith('刷新率低于视频帧率'));
    expect(match('60', '59.94'), '接近 1×（非精确匹配）');
  });

  test('withholds conclusions on bad or conflicting readings', () {
    expect(match('NaN', '120'), '未确认');
    expect(match('24', '0'), '未确认');
    expect(match('24', '48', speed: ''), '未确认');
    expect(match('24', '48', estimate: '60'), startsWith('暂不判断'));
    expect(match('23.976', '119.88', estimate: '24'), '5× 整数倍匹配');
  });

  test('suggests only nominal alternatives better than the active timing', () {
    const probe = PlaybackProbe({'container-fps': '23.976', 'speed': '1'});
    expect(
        VideoRefreshMatch.suggestNominalTrial(probe,
            currentHz: 60, nominalModes: [24, 48, 120]),
        48);
    expect(
        VideoRefreshMatch.suggestNominalTrial(probe,
            currentHz: 120000 / 1001, nominalModes: [24, 48, 120]),
        isNull);
    expect(
        VideoRefreshMatch.suggestNominalTrial(probe,
            currentHz: 60, nominalModes: [25, 50, 75]),
        isNull);
    const unstable = PlaybackProbe({
      'container-fps': '23.976',
      'estimated-vf-fps': '29.97',
      'speed': '1',
    });
    expect(
        VideoRefreshMatch.suggestNominalTrial(unstable,
            currentHz: 60, nominalModes: [24, 48, 120]),
        isNull);
  });
}

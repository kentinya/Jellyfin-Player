import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_diagnostics.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

const _movie = JellyfinItem(id: 'test', name: 'Film', type: 'Movie');

void main() {
  test('active display distinguishes API unavailable, no modes and named modes',
      () {
    expect(AndroidHdrDisplayCapabilities.parse(null), isNull);
    expect(
        AndroidHdrDisplayCapabilities.parse({
          'types': [2, '0']
        }),
        isNull);
    expect(
        AndroidHdrDisplayCapabilities.parse({
          'types': [],
          'modeSpecific': true,
        })!
            .label,
        '当前显示模式未报告 HDR 格式');
    expect(
        AndroidHdrDisplayCapabilities.parse({
          'types': [4, 2, 1, 1, 3],
          'modeSpecific': true,
        })!
            .label,
        'HDR10 / HDR10+ / HLG / Dolby Vision');
  });

  test(
      'original DV, decoded SDR, renderer PQ and display support are not combined',
      () async {
    const plan = PlaybackPlan(item: _movie, mediaSourceId: 'original', tracks: [
      MediaTrackInfo(
          type: 'Video',
          codec: 'hevc',
          dolbyVisionProfile: 8,
          dvBlSignalCompatibilityId: 1,
          videoRangeType: 'DOVIWithHDR10')
    ]);
    final properties = <String>[];
    final result = await MobileHdrDiagnostics.read(
      plan: plan,
      property: (name) async {
        properties.add(name);
        return switch (name) {
          'video-dec-params/gamma' => 'bt.1886',
          'video-dec-params/primaries' => 'bt.709',
          'video-target-params/gamma' => 'pq',
          'video-target-params/primaries' => 'bt.2020',
          _ => throw StateError('wrong property'),
        };
      },
      displayRead: () async => AndroidHdrDisplayCapabilities.parse({
        'types': [1, 2],
        'modeSpecific': true,
      }),
    );
    expect(properties, hasLength(4));
    expect(result.rows['原片动态范围（Jellyfin）'], 'Dolby Vision P8.1');
    expect(result.rows['解码后色彩（mpv）'], 'BT.1886 · BT.709');
    expect(result.rows['渲染目标色彩（mpv）'], 'PQ · BT.2020');
    expect(result.rows['当前屏幕支持的 HDR 格式'], 'HDR10 / Dolby Vision');
    expect(result.rows['屏幕实际输出'], startsWith('未确认'));
  });

  test('unknown tracks and target do not quietly become SDR', () {
    const plan = PlaybackPlan(item: _movie, mediaSourceId: 'm', tracks: [
      MediaTrackInfo(type: 'Video', codec: 'hevc'),
      MediaTrackInfo(type: 'Video', codec: 'h264', videoRangeType: 'SDR'),
    ]);
    final source = MobileHdrDiagnostics.selectSourceTrack(plan);
    expect(source, isNull);
    final rows = MobileHdrDiagnostics(
            source: source,
            targetGamma: 'auto',
            targetPrimaries: 'unknown',
            decoderGamma: 'hlg')
        .rows;
    expect(rows['原片动态范围（Jellyfin）'], '未报告');
    expect(rows['渲染目标色彩（mpv）'], '未报告');
    expect(rows['解码后色彩（mpv）'], 'HLG');
    expect(rows['屏幕实际输出'], startsWith('未确认'));
  });

  test('unknown HDR flavor stays generic; a tagged SDR track stays SDR', () {
    expect(
        const MobileHdrDiagnostics(
            source: MediaTrackInfo(
          type: 'Video',
          colorTransfer: 'smpte2084',
        )).rows['原片动态范围（Jellyfin）'],
        'HDR');
    expect(
        const MobileHdrDiagnostics(
            source: MediaTrackInfo(
          type: 'Video',
          videoRangeType: 'SDR',
        )).rows['原片动态范围（Jellyfin）'],
        'SDR');
  });
}

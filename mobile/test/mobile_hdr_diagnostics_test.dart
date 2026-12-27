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

  test('HDR snapshots accept optional desired luminance in cd/m²', () {
    final caps = AndroidHdrDisplayCapabilities.parse({
      'types': [2, 3],
      'modeSpecific': true,
      'desiredMaxLuminance': 725.5,
      'desiredMaxAverageLuminance': 400,
      'desiredMinLuminance': 0,
    })!;
    expect(caps.desiredMaxLuminance, 725.5);
    expect(caps.desiredMaxAverageLuminance, 400);
    expect(caps.desiredMinLuminance, 0);
    expect(
        MobileHdrDiagnostics(display: caps).rows['屏幕声明的 HDR 亮度能力'],
        '峰值 725.5 nit · 最大帧均值 400.0 nit · 最小值 0.0 nit（非实时亮度）');

    final legacy = AndroidHdrDisplayCapabilities.parse({
      'types': [2],
      'modeSpecific': false,
    })!;
    expect(legacy.supportsHdr10, isTrue);
    expect(legacy.luminanceLabel, isNull);
    expect(MobileHdrDiagnostics(display: legacy).rows,
        isNot(contains('屏幕声明的 HDR 亮度能力')));
  });

  test('unusable luminance does not invalidate the reported HDR formats', () {
    for (final value in [
      null,
      -1,
      0,
      double.nan,
      double.infinity,
      '800',
      9,
      10001,
    ]) {
      final caps = AndroidHdrDisplayCapabilities.parse({
        'types': [2],
        'modeSpecific': false,
        'desiredMaxLuminance': value,
        'desiredMaxAverageLuminance': -1,
        'desiredMinLuminance': double.nan,
      })!;
      expect(caps.supportsHdr10, isTrue);
      expect(caps.luminanceLabel, isNull, reason: 'value=$value');
    }
    for (final field in ['desiredMaxAverageLuminance', 'desiredMinLuminance']) {
      final caps = AndroidHdrDisplayCapabilities.parse({
        'types': [3],
        'modeSpecific': true,
        'desiredMaxLuminance': 500,
        field: 600,
      })!;
      expect(caps.types, {3});
      expect(caps.desiredMaxLuminance, isNull);
    }
    final sdr = AndroidHdrDisplayCapabilities.parse({
      'types': [],
      'modeSpecific': true,
      'desiredMaxLuminance': 800,
    })!;
    expect(sdr.desiredMaxLuminance, isNull);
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
          'video-out-params/gamma' => 'bt.1886',
          'video-out-params/primaries' => 'bt.709',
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
    expect(properties, hasLength(6));
    expect(result.rows['原片动态范围（Jellyfin）'], 'Dolby Vision P8.1');
    expect(result.rows['解码后色彩（mpv）'], 'BT.1886 · BT.709');
    expect(result.rows['滤镜后色彩（mpv）'], 'BT.1886 · BT.709');
    expect(result.rows['渲染目标色彩（mpv）'], 'PQ · BT.2020');
    expect(result.rows['链路观察'], contains('解码读数为 SDR'));
    expect(result.rows['当前屏幕支持的 HDR 格式'], 'HDR10 / Dolby Vision');
    expect(result.rows['屏幕实际输出'], startsWith('未确认'));
  });

  test(
      'locates the earliest observed SDR stage without claiming display output',
      () {
    const filtered = MobileHdrDiagnostics(
        decoderGamma: 'pq', filterGamma: 'bt.1886', targetGamma: 'srgb');
    expect(filtered.chainObservation, contains('滤镜出口已报告 SDR'));
    const rendered = MobileHdrDiagnostics(
        decoderGamma: 'pq', filterGamma: 'pq', targetGamma: 'srgb');
    expect(rendered.chainObservation, contains('渲染目标已报告 SDR'));
    const missing =
        MobileHdrDiagnostics(decoderGamma: 'pq', targetGamma: 'srgb');
    expect(missing.chainObservation, contains('不能定位转换位置'));
    const stillHdr = MobileHdrDiagnostics(
        decoderGamma: 'pq', filterGamma: 'pq', targetGamma: 'pq');
    expect(stillHdr.chainObservation, contains('屏幕输出仍未确认'));
    expect(stillHdr.rows['屏幕实际输出'], startsWith('未确认'));
  });

  test('diagnostic copy only includes fixed colour and delivery fields', () {
    final copy = MobileHdrDiagnostics.copyText({
      '片名': 'Private movie',
      '服务器': 'private.invalid',
      '服务器请求的原因': 'private URL and token',
      '协商的送流方式': '原画直放',
      '滤镜后色彩（mpv）': 'PQ · BT.2020',
      '屏幕实际输出': '未确认',
    });
    expect(copy, contains('滤镜后色彩（mpv）：PQ · BT.2020'));
    expect(copy, contains('协商的送流方式：原画直放'));
    expect(copy, contains('屏幕实际输出：未确认'));
    expect(copy, isNot(contains('Private')));
    expect(copy, isNot(contains('private')));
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

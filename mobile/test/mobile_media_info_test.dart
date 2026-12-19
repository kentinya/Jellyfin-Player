import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_media_info.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_options.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

final plan = PlaybackPlan(
  item: const JellyfinItem(id: 'privateItem', name: 'Movie', type: 'Movie'),
  mediaSourceId: 'privateEdition',
  container: 'mkv',
  bitrate: 14000000,
  tracks: const [
    MediaTrackInfo(type: 'Video', codec: 'hevc', width: 3840, height: 2160,
        frameRate: 23.976, bitDepth: 10, videoRangeType: 'HDR10'),
    MediaTrackInfo(type: 'Audio', codec: 'truehd', language: 'eng',
        channelCount: 8, sampleRate: 48000, isDefault: true),
    MediaTrackInfo(type: 'Audio', codec: 'aac', language: 'zho', channelCount: 2),
    MediaTrackInfo(type: 'Subtitle', index: 4, codec: 'pgssub',
        language: 'eng', isForced: true, isExternal: false),
    MediaTrackInfo(type: 'Subtitle', index: 5, codec: 'srt',
        language: 'zho', isExternal: true),
  ],
  externalSubtitles: [
    ExternalSubtitle(
      label: 'privateSubtitle',
      index: 5,
      uri: Uri.parse('https://example.test/private?api_key=secret'),
    ),
  ],
);

void main() {
  testWidgets('playback gear opens source metadata and groups the original tracks',
      (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Center(child: MobileVideoOptionsButton(
        readRate: () => 1,
        setRate: (_) async {},
        readChapters: () async => [],
        readDiagnostics: () async => {},
        readMediaInfo: () => plan,
        currentPosition: () => Duration.zero,
        readSegment: () => null,
        seekTo: (_) async {},
      )),
    )));
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('媒体信息'));
    await tester.pumpAndSettle();
    expect(find.text('当前片源 · Jellyfin 元数据'), findsOneWidget);
    final scroll = find.descendant(
      of: find.byKey(const ValueKey('mobile-media-info-list')),
      matching: find.byType(Scrollable),
    );
    for (final value in ['3840 × 2160', '23.976 fps', 'TRUEHD', '48000 Hz',
      '音轨 2', '字幕（2）', 'PGSSUB', '外挂']) {
      await tester.scrollUntilVisible(find.text(value), 75, scrollable: scroll);
      expect(find.text(value), findsWidgets);
    }
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('privateSubtitle'), findsNothing);
    expect(find.text('privateEdition'), findsNothing);
  });

  testWidgets('missing metadata reports unknown without suggesting live output',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: MobileMediaInfoPanel(plan: null)),
    ));
    expect(find.text('暂无当前片源信息'), findsOneWidget);
    expect(find.textContaining('已确认输出'), findsNothing);
  });
}

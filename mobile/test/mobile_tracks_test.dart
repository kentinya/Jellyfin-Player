import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_track_button.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  testWidgets('real tracks and selection are read live; subtitles can be off',
      (tester) async {
    const english =
        AudioTrack('1', null, 'eng', codec: 'aac', channels: 'stereo');
    const chinese = AudioTrack('2', null, 'zho');
    const subs = SubtitleTrack('3', null, 'zh-Hans', codec: 'mov_text');
    final tracks = Tracks(
      audio: [AudioTrack.auto(), AudioTrack.no(), english, chinese],
      subtitle: [SubtitleTrack.auto(), SubtitleTrack.no(), subs],
    );
    var current = Track(audio: english, subtitle: subs);
    final selected = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          actions: [
            MobileTrackButton(
              available: () => tracks,
              selected: () => current,
              selectAudio: (track) async {
                selected.add('audio:${track.id}');
                current = current.copyWith(audio: track);
              },
              selectSubtitle: (track) async {
                selected.add('subtitle:${track.id}');
                current = current.copyWith(subtitle: track);
              },
            ),
          ],
        ),
      ),
    ));
    Future<void> open() async {
      await tester.tap(find.byTooltip('音轨与字幕'));
      await tester.pumpAndSettle();
    }

    bool active(String label) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, label)).selected;
    await open();
    expect(active('英语'), isTrue);
    expect(find.text('AAC · stereo'), findsOneWidget);
    await tester.tap(find.text('中文'));
    await tester.pumpAndSettle();
    expect(selected, ['audio:2']);
    await open();
    expect(active('中文'), isTrue);
    final off = find.text('关闭字幕');
    await tester.ensureVisible(off);
    await tester.tap(off);
    await tester.pumpAndSettle();
    expect(selected, ['audio:2', 'subtitle:no']);
    await open();
    expect(active('关闭字幕'), isTrue);
  });

  testWidgets('unavailable and external tracks are not offered',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(actions: [
          MobileTrackButton(
            available: () => Tracks(
              subtitle: [
                SubtitleTrack.uri('https://example.test/subs',
                    title: 'External'),
              ],
            ),
            selected: () => const Track(),
            selectAudio: (_) async => fail('Must not change audio'),
            selectSubtitle: (_) async => fail('Must not change subtitles'),
          ),
        ]),
      ),
    ));
    await tester.tap(find.byTooltip('音轨与字幕'));
    await tester.pumpAndSettle();
    expect(find.text('没有检测到内封音轨'), findsOneWidget);
    expect(find.text('这部片没有可选的内封字幕'), findsOneWidget);
    expect(find.text('External'), findsNothing);
    expect(find.text('自动选择字幕'), findsNothing);
  });
}

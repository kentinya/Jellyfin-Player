import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_track_button.dart';
import 'package:media_kit/media_kit.dart';

const _compact = ValueKey('mobile-compact-track-menu');

Widget _player({
  required Tracks Function() available,
  required Track Function() selected,
  required Future<void> Function(AudioTrack) audio,
  required Future<void> Function(SubtitleTrack) subtitle,
}) =>
    MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          actions: [
            for (final kind in MobileTrackKind.values)
              MobileTrackButton(
                kind: kind,
                available: available,
                selected: selected,
                selectAudio: audio,
                selectSubtitle: subtitle,
              ),
          ],
        ),
      ),
    );

Future<void> _open(WidgetTester t, String label) async {
  await t.tap(find.byTooltip(label));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
      'audio and subtitle entries are isolated and selection stays live',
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
    await tester.pumpWidget(_player(
      available: () => tracks,
      selected: () => current,
      audio: (track) async {
        selected.add('audio:${track.id}');
        current = current.copyWith(audio: track);
      },
      subtitle: (track) async {
        selected.add('subtitle:${track.id}');
        current = current.copyWith(subtitle: track);
      },
    ));

    bool active(String label) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, label)).selected;
    await _open(tester, '音轨');
    expect(active('英语'), isTrue);
    expect(find.text('AAC · stereo'), findsOneWidget);
    expect(find.text('关闭字幕'), findsNothing);
    await tester.tap(find.text('中文'));
    await tester.pumpAndSettle();
    expect(selected, ['audio:2']);

    await _open(tester, '音轨');
    expect(active('中文'), isTrue);
    await tester.tap(find.byTooltip('关闭选择面板'));
    await tester.pumpAndSettle();
    await _open(tester, '字幕');
    expect(find.text('英语'), findsNothing);
    await tester.tap(find.text('关闭字幕'));
    await tester.pumpAndSettle();
    expect(selected, ['audio:2', 'subtitle:no']);
    await _open(tester, '字幕');
    expect(active('关闭字幕'), isTrue);
  });

  testWidgets('unavailable and untrusted external tracks are not offered',
      (tester) async {
    await tester.pumpWidget(_player(
      available: () => Tracks(subtitle: [
        SubtitleTrack.uri('https://example.test/subs', title: 'External'),
      ]),
      selected: () => const Track(),
      audio: (_) async => fail('Must not change audio'),
      subtitle: (_) async => fail('Must not change subtitles'),
    ));
    await _open(tester, '音轨');
    expect(find.text('没有检测到内封音轨'), findsOneWidget);
    expect(find.text('这部片没有可选的内封字幕'), findsNothing);
    await tester.tap(find.byTooltip('关闭选择面板'));
    await tester.pumpAndSettle();
    await _open(tester, '字幕');
    expect(find.text('这部片没有可选的内封字幕'), findsOneWidget);
    expect(find.text('External'), findsNothing);
    expect(find.text('自动选择字幕'), findsNothing);
  });

  for (final size in [const Size(320, 640), const Size(780, 360)]) {
    testWidgets('short track menus fit the viewport at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_player(
        available: () => const Tracks(audio: [
          AudioTrack('1', '国语 · 立体声', 'zh'),
          AudioTrack('2', '英语 · 立体声', 'en'),
        ]),
        selected: () => const Track(),
        audio: (_) async {},
        subtitle: (_) async {},
      ));
      await _open(tester, '音轨');
      final menu = find.byKey(_compact);
      final bounds = tester.getRect(menu);
      expect(find.ancestor(of: menu, matching: find.byType(BackdropFilter)),
          findsOneWidget);
      final frame = tester.widget<Material>(
        find.ancestor(of: menu, matching: find.byType(Material)).first,
      );
      expect(frame.elevation, 0);
      expect(ModalRoute.of(tester.element(menu))?.barrierColor,
          Colors.transparent);
      expect(bounds.height, lessThan(220));
      if (size.width > size.height) {
        expect(bounds.width, lessThan(310));
        expect(bounds.left, greaterThan(size.width / 2));
        expect(bounds.bottom, lessThan(size.height - 70));
      } else {
        expect(bounds.bottom, size.height);
      }
      await tester.tapAt(const Offset(20, 100));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

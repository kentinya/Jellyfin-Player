import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_episode_picker.dart';
import 'package:jellyfin_cinema_mobile/mobile_player_panel.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  testWidgets('shows ordered episodes and returns selected episode only',
      (tester) async {
    const first = JellyfinItem(
        id: 'a',
        name: '开篇',
        type: 'Episode',
        parentIndexNumber: 1,
        indexNumber: 1);
    const second = JellyfinItem(
        id: 'b',
        name: '第二集',
        type: 'Episode',
        parentIndexNumber: 1,
        indexNumber: 2);
    JellyfinItem? selected;
    await tester.pumpWidget(MaterialApp(
      theme: CinemaGlassPalette.light.theme,
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    selected = await showMobileEpisodes(context,
                        episodes: Future.value([second, first]), activeId: 'a');
                  },
                  child: const Text('Open'),
                )),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(find.byType(MobilePlayerGlass), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
    final active = find.byKey(const ValueKey('choose-episode-a'));
    final next = find.byKey(const ValueKey('choose-episode-b'));
    expect(tester.getTopLeft(active).dy, lessThan(tester.getTopLeft(next).dy));
    final row = tester.widget<ListTile>(active);
    expect(row.onTap, isNull);
    expect(row.selected, isTrue);
    expect(row.selectedTileColor?.a, 1.0);
    expect(row.selectedTileColor, isNot(CinemaGlassPalette.light.surface));
    expect((row.shape as RoundedRectangleBorder).side.color,
        CinemaGlassPalette.light.accent);
    final badge = find.descendant(of: active, matching: find.text('当前播放'));
    expect(badge.hitTestable(), findsOneWidget);
    expect(tester.widget<Text>(badge).style?.color, Colors.white);
    await tester.tap(active);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(selected, second);
  });

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    testWidgets('opens on the playing season and episode at $size',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final episodes = List.generate(
        50,
        (index) => JellyfinItem(
            id: 'e$index',
            name: '剧集 $index',
            type: 'Episode',
            parentIndexNumber: index < 15 ? index + 1 : 16,
            indexNumber: index < 15 ? 1 : index - 14),
      );
      final load = Completer<List<JellyfinItem>>();
      JellyfinItem? selected;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  final anchor = MobilePlayerAnchor.capture(context);
                  expect(anchor, isNotNull);
                  selected = await showMobileEpisodes(context,
                      episodes: load.future, activeId: 'e48', anchor: anchor);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(find.byType(MobilePlayerGlass), findsNothing);
      await tester.pump(const Duration(milliseconds: 160));
      final panel = find.byType(MobilePlayerGlass);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 90));
      final loadingBounds = tester.getRect(panel);
      load.complete(episodes.reversed.toList());
      await tester.pump();
      expect(tester.getRect(panel), loadingBounds);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final topOfSeason = find.byKey(const ValueKey('choose-episode-e15'));
      expect(topOfSeason.hitTestable(), findsNothing,
          reason: 'Never expose the list at its initial unpositioned offset.');
      final playingSeason = find.widgetWithText(ChoiceChip, '第 16 季');
      final previousSeason = find.widgetWithText(ChoiceChip, '第 15 季');
      final active = find.byKey(const ValueKey('choose-episode-e48'));
      final previous = find.byKey(const ValueKey('choose-episode-e14'));
      await tester.pumpAndSettle();
      expect(tester.getRect(panel), loadingBounds);
      expect(playingSeason.hitTestable(), findsOneWidget);
      expect(tester.widget<ChoiceChip>(playingSeason).selected, isTrue);
      expect(active.hitTestable(), findsOneWidget);
      expect(tester.widget<ListTile>(active).selected, isTrue);
      expect(previous, findsNothing);
      expect(tester.getSize(panel).width,
          lessThanOrEqualTo(size.width > size.height ? 280 : 320));
      expect(tester.getSize(panel).height, lessThanOrEqualTo(308));
      expect(tester.getSize(active).height, inInclusiveRange(44, 48));

      await tester.tap(previousSeason);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(previousSeason).selected, isTrue);
      expect(previous.hitTestable(), findsOneWidget);
      expect(active, findsNothing);
      expect(selected, isNull);

      await tester.tap(playingSeason);
      await tester.pumpAndSettle();
      expect(active.hitTestable(), findsOneWidget);
      expect(selected, isNull);
      await tester.tap(find.byKey(const ValueKey('choose-episode-e49')));
      await tester.pumpAndSettle();
      expect(selected, same(episodes.last));
    });
  }

  testWidgets('a pending picker does not open after leaving playback',
      (tester) async {
    final load = Completer<List<JellyfinItem>>();
    Future<JellyfinItem?>? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => result =
              showMobileEpisodes(context, episodes: load.future, activeId: 'a'),
          child: const Text('Open'),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpWidget(const SizedBox.shrink());
    load.complete(const []);
    await tester.pump();
    expect(await result, isNull);
    expect(find.byType(MobilePlayerGlass), findsNothing);
  });

  testWidgets('orders season chips and keeps unnumbered episodes last',
      (tester) async {
    const episodes = [
      JellyfinItem(id: 'other', name: '未分季的一集', type: 'Episode'),
      // Exercise a numbered season beyond sortEpisodes' missing-number value.
      JellyfinItem(
          id: 'later',
          name: '后续季',
          type: 'Episode',
          parentIndexNumber: 1000000),
      JellyfinItem(
          id: 'two', name: '正片', type: 'Episode', parentIndexNumber: 2),
      JellyfinItem(
          id: 'special', name: '番外', type: 'Episode', parentIndexNumber: 0),
    ];
    JellyfinItem? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showMobileEpisodes(context,
                  episodes: Future.value(episodes), activeId: 'other');
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .map((chip) => (chip.label as Text).data),
      ['特别篇', '第 2 季', '第 1000000 季', '其他剧集'],
    );
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '其他剧集'))
            .selected,
        isTrue);
    expect(find.text('未分季的一集').hitTestable(), findsOneWidget);
    expect(find.text('番外'), findsNothing);
    final specials = find.widgetWithText(ChoiceChip, '特别篇');
    await tester.ensureVisible(specials);
    await tester.tap(specials);
    await tester.pumpAndSettle();
    expect(find.text('未分季的一集'), findsNothing);
    expect(selected, isNull);
    await tester.tap(find.text('番外'));
    await tester.pumpAndSettle();
    expect(selected, same(episodes.last));
  });
}

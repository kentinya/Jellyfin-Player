// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/screen_library_view.dart';

const first = JellyfinItem(
    id: 'first', name: 'Title older', type: 'Movie', year: 2002, played: true);
const second =
    JellyfinItem(id: 'second', name: 'Title newer', type: 'Movie', year: 2024);
const series = JellyfinItem(id: 'series', name: 'Show title', type: 'Series');
const resume = JellyfinItem(
    id: 'e1',
    name: 'First episode',
    type: 'Episode',
    seriesId: 'series',
    seriesName: 'Show title',
    parentIndexNumber: 1,
    indexNumber: 1,
    playbackPositionTicks: 200,
    runTimeTicks: 500);
const sameShow = JellyfinItem(
    id: 'e2',
    name: 'Other episode',
    type: 'Episode',
    seriesId: 'series',
    seriesName: 'Show title',
    parentIndexNumber: 1,
    indexNumber: 2);
const upNext = JellyfinItem(
    id: 'e3',
    name: 'Next episode',
    type: 'Episode',
    seriesId: 'different',
    seriesName: 'Second show',
    parentIndexNumber: 2,
    indexNumber: 3);

void main() {
  late JellyfinApi api;
  setUp(() =>
      api = JellyfinApi(deviceId: 'test')..setServer('https://example.test'));
  tearDown(() => api.dispose());

  Widget screen(
    int tab, {
    List<JellyfinItem> items = const [first, second, series],
    List<JellyfinItem> watch = const [resume],
    List<JellyfinItem> next = const [sameShow, upNext],
    ValueChanged<JellyfinItem>? onOpen,
    ValueChanged<JellyfinItem>? onPlay,
    ValueChanged<int>? onNavigate,
  }) =>
      MaterialApp(
          home: Scaffold(
              body: ScreenLibraryView(
        tab: tab,
        api: api,
        items: items,
        resume: watch,
        upNext: next,
        onOpen: onOpen ?? (_) {},
        onPlay: onPlay ?? (_) {},
        onNavigate: onNavigate ?? (_) {},
      )));

  testWidgets('home resumes the episode and links to the separate movie shelf',
      (tester) async {
    JellyfinItem? played;
    int? tab;
    await tester.pumpWidget(
        screen(0, onPlay: (item) => played = item, onNavigate: (i) => tab = i));
    expect(find.text('继续观看'), findsOneWidget);
    expect(find.text('接下来追'), findsOneWidget);
    expect(find.text(sameShow.subtitle), findsNothing);
    await tester.tap(find.byTooltip('继续播放 Show title'));
    expect(played, resume);
    await tester.scrollUntilVisible(find.text('逛电影库'), 220,
        scrollable: find.byType(Scrollable).first);
    final link = find.text('查看全部').first;
    await tester.ensureVisible(link);
    await tester.tap(link);
    expect(tab, 1);
  });

  testWidgets('movies filter watched status and sort by release year',
      (tester) async {
    await tester.pumpWidget(screen(1));
    expect(find.text('Show title'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '未看'));
    await tester.pump();
    expect(find.text('Title older'), findsNothing);
    expect(find.text('Title newer'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
    await tester.pump();
    await tester.tap(find.byTooltip('电影排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发行年份'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Title newer')).dx,
        lessThan(tester.getTopLeft(find.text('Title older')).dx));
  });

  testWidgets('series resumes the current episode and opens series cards',
      (tester) async {
    JellyfinItem? opened;
    await tester.pumpWidget(screen(2, onOpen: (i) => opened = i));
    expect(find.text('Title older'), findsNothing);
    expect(find.byTooltip('继续播放 Show title'), findsOneWidget);
    final card = find.byKey(const ValueKey('series'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    expect(opened, series);
  });

  testWidgets('empty home has an explicit empty state', (tester) async {
    await tester.pumpWidget(screen(0, items: [], watch: [], next: []));
    expect(find.text('还没有可浏览的影视内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

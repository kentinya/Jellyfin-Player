import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_episode_picker.dart';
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
    await tester.pumpAndSettle();
    final active = find.byKey(const ValueKey('choose-episode-a'));
    final next = find.byKey(const ValueKey('choose-episode-b'));
    expect(tester.getTopLeft(active).dy, lessThan(tester.getTopLeft(next).dy));
    expect(tester.widget<ListTile>(active).enabled, isFalse);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(selected, second);
  });
}

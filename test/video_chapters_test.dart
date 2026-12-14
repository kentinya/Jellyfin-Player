// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_chapters.dart';
import 'package:jellyfin_universal_player/video_playback_panels.dart';

void main() {
  test('reads precise starts, sorts, removes duplicates and out-of-range data',
      () async {
    const properties = {
      'chapter-list/count': '5',
      'chapter-list/0/time': '7.125',
      'chapter-list/0/title': '第二幕',
      'chapter-list/1/time': '0',
      'chapter-list/2/time': '7.125',
      'chapter-list/3/time': '40',
      'chapter-list/4/time': 'NaN',
    };
    final items = await VideoChapter.read((key) async => properties[key] ?? '',
        duration: const Duration(seconds: 40), isCurrent: () => true);
    expect(items.map((e) => e.title), ['第 2 章', '第二幕']);
    expect(items.last.start, const Duration(milliseconds: 7125));
  });

  test('discards results after the playback source changes', () async {
    var current = true;
    final items = await VideoChapter.read((key) async {
      current = false;
      return '1';
    }, duration: const Duration(minutes: 1), isCurrent: () => current);
    expect(items, isEmpty);
  });

  testWidgets('a chapter returns its local seek time', (tester) async {
    Duration? picked;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: Builder(
          builder: (ctx) => TextButton(
                child: const Text('打开'),
                onPressed: () async {
                  picked = await showDialog<Duration>(
                      context: ctx,
                      builder: (dialog) => Dialog(
                          child: buildPlaybackChapterPanel(dialog,
                              chapters: Future.value(const [
                                VideoChapter('第二幕', Duration(seconds: 5))
                              ]),
                              position: Duration.zero,
                              format: (d) => '${d.inSeconds}s')));
                },
              )),
    )));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二幕'));
    await tester.pumpAndSettle();
    expect(picked, const Duration(seconds: 5));
  });
}

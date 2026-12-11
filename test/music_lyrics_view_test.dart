// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/music_lyrics.dart';
import 'package:jellyfin_universal_player/music_lyrics_view.dart';

void main() {
  const lyrics = [
    MusicLyricLine(text: 'The street lights fade', start: Duration.zero),
    MusicLyricLine(
        text: 'We keep the night awake', start: Duration(seconds: 8)),
    MusicLyricLine(text: 'A little longer', start: Duration(seconds: 15)),
  ];

  testWidgets('desktop puts lyrics beside the artwork and keeps lyric seek',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Duration? target;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MusicLyricsView(
        title: 'A Little Longer',
        artist: 'The Night Lines',
        album: 'After Hours',
        artwork:
            const ColoredBox(key: ValueKey('artwork'), color: Colors.purple),
        reload: () async => lyrics,
        position: const Duration(seconds: 9),
        duration: const Duration(minutes: 3),
        seek: (value) => target = value,
      )),
    ));
    await tester.pumpAndSettle();

    final artwork = tester.getRect(find.byKey(const ValueKey('artwork')));
    final line = find.text('We keep the night awake');
    expect(artwork.right, lessThan(tester.getRect(line).left));
    final style = tester.widget<AnimatedDefaultTextStyle>(
      find
          .ancestor(of: line, matching: find.byType(AnimatedDefaultTextStyle))
          .first,
    );
    expect(style.style.fontSize, 28);
    expect(style.style.fontWeight, FontWeight.w800);
    await tester.tap(line);
    expect(target, const Duration(seconds: 8));

    await tester.tap(find.text('正在跟随'));
    await tester.pumpAndSettle();
    expect(find.text('重新跟随'), findsOneWidget);
    await tester.tap(find.text('重新跟随'));
    await tester.pumpAndSettle();
    expect(find.text('正在跟随'), findsOneWidget);
  });

  testWidgets('compact layout stacks, and untimed lyrics remain legible',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(490, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MusicLyricsView(
        title: 'Small window',
        artwork:
            const ColoredBox(key: ValueKey('artwork'), color: Colors.purple),
        reload: () async => const [MusicLyricLine(text: 'A plain lyric line')],
        position: Duration.zero,
        seek: null,
      )),
    ));
    await tester.pumpAndSettle();
    final artwork = tester.getRect(find.byKey(const ValueKey('artwork')));
    final line = tester.getRect(find.text('A plain lyric line'));
    expect(artwork.bottom, lessThan(line.top));
    expect(find.text('正在跟随'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

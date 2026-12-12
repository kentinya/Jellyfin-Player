// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_playback_loading.dart';
import 'package:jellyfin_universal_player/video_playback_route.dart';

Widget _screen(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('video route opens and returns without a transition',
      (tester) async {
    const player = Key('video-surface');
    const details = Key('details');
    await tester.pumpWidget(_screen(Builder(builder: (context) {
      return Center(
        key: details,
        child: TextButton(
          onPressed: () => Navigator.of(context).push(VideoPlaybackRoute<void>(
            builder: (playerContext) => Scaffold(
              key: player,
              backgroundColor: Colors.black,
              body: TextButton(
                onPressed: () => Navigator.of(playerContext).pop(),
                child: const Text('返回详情'),
              ),
            ),
          )),
          child: const Text('播放'),
        ),
      );
    })));

    final detailsSize = tester.getSize(find.byKey(details));
    await tester.tap(find.text('播放'));
    await tester.pump();
    expect(find.byKey(details), findsNothing);
    expect(tester.getSize(find.byKey(player)), detailsSize);
    await tester.tap(find.text('返回详情'));
    await tester.pump();
    expect(find.byKey(player), findsNothing);
    expect(find.byKey(details), findsOneWidget);
  });

  testWidgets('fast playback never flashes a loading notice', (tester) async {
    await tester.pumpWidget(_screen(const VideoPlaybackLoadingNotice()));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('正在准备播放'), findsNothing);
    await tester.pumpWidget(_screen(const Text('播放中')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('正在准备播放'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('slow playback uses a static label and a new video resets it',
      (tester) async {
    await tester.pumpWidget(
        _screen(const VideoPlaybackLoadingNotice(key: ValueKey('episode-1'))));
    await tester.pump(const Duration(milliseconds: 249));
    expect(find.text('正在准备播放'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('正在准备播放'), findsOneWidget);
    expect(find.byType(ProgressIndicator), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(
        _screen(const VideoPlaybackLoadingNotice(key: ValueKey('episode-2'))));
    expect(find.text('正在准备播放'), findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('正在准备播放'), findsOneWidget);
  });
}

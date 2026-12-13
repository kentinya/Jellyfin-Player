// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_first_picture.dart';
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

  testWidgets('fast playback never flashes a loading indicator',
      (tester) async {
    await tester.pumpWidget(_screen(const VideoPlaybackLoadingNotice()));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(_screen(const Text('播放中')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('slow playback adds only a small cancellable indicator',
      (tester) async {
    await tester.pumpWidget(_screen(const VideoPlaybackLoadingNotice()));
    await tester.pump(const Duration(milliseconds: 399));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.getSize(find.byType(CircularProgressIndicator)).width, 12);
    await tester.pumpWidget(_screen(const Text('播放中')));
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
      'artwork stays opaque until picture readiness, then only it fades',
      (tester) async {
    final png = Uint8List.fromList(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==',
    ));
    final image = MemoryImage(png);
    var reveals = 0;
    Widget cover(bool wait, {bool fading = true}) => _screen(Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(key: Key('video-behind'), color: Colors.green),
            VideoPlaybackArtwork(
                visible: wait,
                image: image,
                fading: fading,
                onRevealed: () => reveals++),
          ],
        ));
    final opacity = find.descendant(
        of: find.byType(VideoPlaybackArtwork),
        matching: find.byType(FadeTransition));
    await tester.pumpWidget(cover(true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<FadeTransition>(opacity).opacity.value, 1);
    expect(reveals, 0);
    await tester.pumpWidget(cover(false));
    await tester.pump(const Duration(milliseconds: 75));
    expect(
        tester.widget<FadeTransition>(opacity).opacity.value, closeTo(.5, .05));
    expect(reveals, 0, reason: 'do not play while the artwork is fading');
    await tester.pump(const Duration(milliseconds: 76));
    expect(tester.widget<FadeTransition>(opacity).opacity.value, 0);
    expect(reveals, 1);
    expect(find.byKey(const Key('video-behind')), findsOneWidget);
    // Windows return must restore a full cover in one Flutter frame.
    await tester.pumpWidget(cover(true, fading: false));
    await tester.pump();
    expect(tester.widget<FadeTransition>(opacity).opacity.value, 1);
    expect(reveals, 1, reason: 'restoring the exit cover does not start audio');
  });

  test('the native probe ignores idle redraws and accepts a fresh video pass',
      () {
    expect(hasFreshVideoPass('fresh:\n\nredraw:\n- OSD: last 1us'), isFalse);
    expect(hasFreshVideoPass('fresh:\n- scale: last 4us\n\nredraw:'), isTrue);
    expect(hasFreshVideoPass(''), isFalse);
  });

  test('a pending native frame result cannot reveal a cancelled open',
      () async {
    var current = true;
    final result = await waitForNativeVideoPicture(
      readPasses: () async {
        current = false;
        return 'fresh:\n- scale: last 4us\n\nredraw:';
      },
      isCurrent: () => current,
    );
    expect(result, isFalse);
  });
}

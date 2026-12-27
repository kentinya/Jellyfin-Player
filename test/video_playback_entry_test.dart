import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_first_picture.dart';
import 'package:jellyfin_universal_player/video_playback_loading.dart';
import 'package:jellyfin_universal_player/video_playback_route.dart';

Widget _screen(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('covered playback transitions keep the viewport at full size',
      (tester) async {
    const player = Key('video-surface');
    const details = Key('details');
    bool? entered;
    final saved = Completer<void>();
    var returned = false;
    await tester.pumpWidget(_screen(Builder(builder: (context) {
      return Center(
        key: details,
        child: TextButton(
          onPressed: () async {
            await pushVideoPlayback<void>(context, (playerContext) {
              final route = ModalRoute.of(playerContext)! as VideoPlaybackRoute;
              route.waitForEntrance().then((value) => entered = value);
              return Scaffold(
                key: player,
                backgroundColor: Colors.black,
                body: TextButton(
                  onPressed: () {
                    route.allowCoveredReturn(saved: saved.future);
                    Navigator.of(playerContext).pop();
                  },
                  child: const Text('返回详情'),
                ),
              );
            });
            returned = true;
          },
          child: const Text('播放'),
        ),
      );
    })));

    final slide = find.byKey(const ValueKey('video-route-slide'));
    double offset() =>
        tester.widget<FractionalTranslation>(slide).translation.dx;
    final detailsSize = tester.getSize(find.byKey(details));
    await tester.tap(find.text('播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(offset(), allOf(greaterThan(0), lessThan(1)));
    expect(entered, isNull);
    expect(find.byKey(details), findsOneWidget);
    expect(tester.getSize(find.byKey(player)), detailsSize);
    await tester.pumpAndSettle();
    expect(entered, isTrue);
    expect(offset(), 0);
    expect(find.byKey(details), findsNothing);
    await tester.tap(find.text('返回详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(offset(), allOf(greaterThan(0), lessThan(1)));
    expect(find.byKey(details), findsOneWidget);
    expect(tester.getSize(find.byKey(player)), detailsSize);
    await tester.pumpAndSettle();
    expect(find.byKey(player), findsNothing);
    expect(returned, isFalse);
    saved.complete();
    await tester.pump();
    expect(returned, isTrue);
  });

  testWidgets('fullscreen back exposes details without a reverse slide',
      (tester) async {
    final resize = Completer<void>();
    final saved = Completer<void>();
    var returned = false;
    await tester.pumpWidget(_screen(Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          await pushVideoPlayback<void>(context, (playerContext) {
            final route = ModalRoute.of(playerContext)! as VideoPlaybackRoute;
            return TextButton(
              onPressed: () {
                route.allowFullscreenReturn(
                  handoff: resize.future,
                  saved: saved.future,
                );
                Navigator.of(playerContext).pop();
              },
              child: const Text('退出全屏播放'),
            );
          });
          returned = true;
        },
        child: const Text('详情'),
      );
    })));
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出全屏播放'));
    await tester.pump();
    expect(find.text('详情'), findsOneWidget);
    expect(find.byKey(const ValueKey('video-route-slide')), findsNothing);
    expect(find.text('退出全屏播放'), findsNothing);
    expect(returned, isFalse);
    resize.complete();
    await tester.pump();
    expect(returned, isFalse);
    saved.complete();
    await tester.pump();
    expect(returned, isTrue);
  });

  testWidgets('reduced motion opens immediately without sliding',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Builder(
          builder: (context) => TextButton(
                onPressed: () =>
                    pushVideoPlayback<void>(context, (_) => const Text('画面')),
                child: const Text('播放'),
              )),
    ));
    await tester.tap(find.text('播放'));
    await tester.pump();
    final video = find.byKey(const ValueKey('video-route-slide'));
    expect(
        tester.widget<FractionalTranslation>(video).translation, Offset.zero);
    expect(find.text('播放'), findsNothing);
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

  testWidgets('artwork wipes away only after readiness and covers the return',
      (tester) async {
    final png = Uint8List.fromList(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==',
    ));
    final image = MemoryImage(png);
    var reveals = 0;
    var covers = 0;
    Widget cover(bool wait, {bool animate = true}) => _screen(Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(key: Key('video-behind'), color: Colors.green),
            VideoPlaybackArtwork(
              key: ValueKey(animate),
              visible: wait,
              image: image,
              animate: animate,
              onRevealed: () => reveals++,
              onCovered: () => covers++,
            ),
          ],
        ));
    final clip = find.byKey(const ValueKey('video-artwork-wipe'));
    double visibleFraction() {
      final size = tester.getSize(clip);
      return tester.widget<ClipRect>(clip).clipper!.getClip(size).width /
          size.width;
    }

    await tester.pumpWidget(cover(true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(visibleFraction(), 1);
    expect(reveals, 0);
    await tester.pumpWidget(cover(false));
    await tester.pump(const Duration(milliseconds: 85));
    expect(visibleFraction(), closeTo(.5, .05));
    expect(reveals, 0,
        reason: 'don’t play while artwork still covers the video');
    await tester.pump(const Duration(milliseconds: 86));
    expect(visibleFraction(), 0);
    expect(reveals, 1);
    expect(find.byKey(const Key('video-behind')), findsOneWidget);

    await tester.pumpWidget(cover(true));
    await tester.pump(const Duration(milliseconds: 85));
    expect(visibleFraction(), closeTo(.5, .05));
    expect(covers, 0,
        reason: 'do not detach the video host before it is covered');
    await tester.pump(const Duration(milliseconds: 86));
    expect(visibleFraction(), 1);
    expect(covers, 1);
    expect(reveals, 1);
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

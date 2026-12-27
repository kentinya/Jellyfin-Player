import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_presentation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  void stub([Future<void>? landscapeDelay]) {
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      if (call.method == 'SystemChrome.setPreferredOrientations' &&
          (call.arguments as List).isNotEmpty) {
        await landscapeDelay;
      }
      return null;
    });
  }

  setUp(calls.clear);
  tearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  List<Object?> orientations() => calls
      .where((call) => call.method == 'SystemChrome.setPreferredOrientations')
      .map((call) => call.arguments)
      .toList();

  test('opening rotates landscape; episodic handoff remains landscape',
      () async {
    stub();
    final presentation = MobilePlaybackPresentation();
    await presentation.enter();
    await presentation.enter();
    expect(orientations(), [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
    ]);
    await presentation.release();
    expect(orientations().last, isEmpty);
    expect(calls.last.arguments, 'SystemUiMode.edgeToEdge');
  });

  test('quick Back restores orientation after pending landscape', () async {
    final nativeRotation = Completer<void>();
    stub(nativeRotation.future);
    final presentation = MobilePlaybackPresentation();
    final enter = presentation.enter();
    final leave = presentation.release();
    nativeRotation.complete();
    await Future.wait([enter, leave]);
    expect(orientations(), [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
      [],
    ]);
    await presentation.enter();
    expect(orientations(), hasLength(2));
  });

  test('closing twice resets orientation only once', () async {
    stub();
    final presentation = MobilePlaybackPresentation();
    await presentation.enter();
    await presentation.release();
    await presentation.release();
    expect(orientations(), hasLength(2));
    expect(orientations().last, isEmpty);
  });

  testWidgets('phone paints its cover and waits for rotation before startup',
      (tester) async {
    stub();
    tester.view.devicePixelRatio = 1;
    tester.view.display.size = const Size(390, 844);
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final presentation = MobilePlaybackPresentation();
    var ready = false;
    unawaited(presentation
        .prepareEntrance(tester.view, current: () => true)
        .then((_) => ready = true));
    expect(orientations(), isEmpty);
    await tester.pump();
    expect(orientations(), hasLength(1));
    expect(ready, isFalse);
    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    expect(ready, isTrue);
    await presentation.release();
  });

  for (final window in [
    const Size(800, 1280),
    const Size(1280, 800),
    const Size(400, 800),
  ]) {
    testWidgets('tablet requests landscape and can play in a $window window',
        (tester) async {
      stub();
      tester.view.devicePixelRatio = 2;
      tester.view.display.size = const Size(2560, 1600);
      tester.view.physicalSize = window * 2;
      addTearDown(tester.view.reset);
      final presentation = MobilePlaybackPresentation();
      var ready = false;
      unawaited(presentation
          .prepareEntrance(tester.view, current: () => true)
          .then((_) => ready = true));
      await tester.pump();
      expect(orientations(), [
        ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
      ]);
      if (window.width < window.height) {
        expect(ready, isFalse);
        await tester.pump(const Duration(milliseconds: 650));
      }
      await tester.pump();
      expect(ready, isTrue);
      expect(tester.view.physicalSize, window * 2);
      expect(calls.last.arguments, 'SystemUiMode.immersiveSticky');
      await presentation.release();
      expect(orientations().last, isEmpty);
      expect(calls.last.arguments, 'SystemUiMode.edgeToEdge');
    });
  }

  testWidgets('startup continues when the system ignores phone rotation',
      (tester) async {
    stub();
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    final presentation = MobilePlaybackPresentation();
    var ready = false;
    unawaited(presentation
        .prepareEntrance(tester.view, current: () => true)
        .then((_) => ready = true));
    await tester.pump();
    expect(ready, isFalse);
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
    expect(ready, isTrue);
    await presentation.release();
  });
}

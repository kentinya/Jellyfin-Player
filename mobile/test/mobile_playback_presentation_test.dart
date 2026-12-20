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
    await presentation.setLandscape(true);
    await presentation.setLandscape(true);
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
    final enter = presentation.setLandscape(true);
    final leave = presentation.release();
    nativeRotation.complete();
    await Future.wait([enter, leave]);
    expect(orientations(), [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
      [],
    ]);
    await presentation.setLandscape(true);
    expect(orientations(), hasLength(2));
  });

  test('manual exit releases rotation without a second reset on close',
      () async {
    stub();
    final presentation = MobilePlaybackPresentation();
    await presentation.setLandscape(true);
    await presentation.setLandscape(false);
    await presentation.release();
    expect(orientations(), hasLength(2));
    expect(orientations().last, isEmpty);
  });
}

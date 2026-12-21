import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_decoder_choice.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_preferences.dart';

void main() {
  test('legacy hardware migrates to auto, explicit hardware round trips',
      () async {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    var stored = 'hardware';
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments['key'], 'mobile_video_decoder_choice');
      switch (call.method) {
        case 'read':
          return stored;
        case 'write':
          stored = call.arguments['value'] as String;
          return null;
        default:
          fail('Unexpected storage method ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await MobilePlaybackPreferences.loadDecoder(),
        MobileDecoderChoice.auto);
    expect(stored, 'v2:auto');
    expect(
        await MobilePlaybackPreferences.saveDecoder(
            MobileDecoderChoice.hardware),
        isTrue);
    expect(await MobilePlaybackPreferences.loadDecoder(),
        MobileDecoderChoice.hardware);
  });

  testWidgets('no decoder is selected before actual readback', (tester) async {
    final changes = <MobileDecoderChoice>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: MobileDecoderPicker(selected: null, onSelected: changes.add),
    )));
    final styles = tester
        .widgetList<TextButton>(find.byType(TextButton))
        .map((button) => button.style?.backgroundColor?.resolve({}));
    expect(styles, everyElement(Colors.transparent));
    await tester.tap(find.byKey(const ValueKey('mobile-decoder-hardware')));
    expect(changes, [MobileDecoderChoice.hardware]);
  });

  testWidgets('selects software only after the user taps it', (tester) async {
    final changes = <MobileDecoderChoice>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MobileDecoderPicker(
            selected: MobileDecoderChoice.hardware,
            onSelected: changes.add,
          ),
        ),
      ),
    );
    expect(changes, isEmpty);
    await tester.tap(find.text('硬解'));
    expect(changes, isEmpty);
    await tester.tap(find.text('软解'));
    expect(changes, [MobileDecoderChoice.software]);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_decoder_choice.dart';

void main() {
  test('legacy hardware migrates to auto, explicit hardware round trips', () {
    expect(MobileDecoderChoice.fromStoredValue('hardware'), MobileDecoderChoice.auto);
    expect(MobileDecoderChoice.fromStoredValue(null), MobileDecoderChoice.auto);
    for (final choice in MobileDecoderChoice.values) {
      expect(MobileDecoderChoice.fromStoredValue(choice.storedValue), choice);
    }
  });

  testWidgets('no decoder is selected before actual readback', (tester) async {
    final changes = <MobileDecoderChoice>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: MobileDecoderPicker(selected: null, onSelected: changes.add),
    )));
    final styles = tester.widgetList<TextButton>(find.byType(TextButton))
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

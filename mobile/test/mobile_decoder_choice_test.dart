import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_decoder_choice.dart';

void main() {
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

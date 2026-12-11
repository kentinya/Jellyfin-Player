// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/window_close_options.dart';

void main() {
  testWidgets('close choices distinguish cancel, tray and exit',
      (tester) async {
    final choices = <WindowCloseChoice?>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () async =>
                      choices.add(await showWindowCloseOptions(context)),
                  child: const Text('close'),
                )),
      ),
    ));
    for (final button in ['取消', '最小化到托盘', '直接退出']) {
      await tester.tap(find.text('close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }
    expect(choices, [null, WindowCloseChoice.tray, WindowCloseChoice.exit]);
  });
}

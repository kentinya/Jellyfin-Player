import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_trickplay.dart';

void main() {
  testWidgets(
      'no tiles falls back to time and only confirms on explicit action',
      (tester) async {
    Duration? confirmed;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    confirmed = await showMobileSeekPreview(
                      context,
                      position: const Duration(seconds: 15),
                      duration: const Duration(minutes: 1),
                      loadSource: () async => null,
                    );
                  },
                  child: const Text('Open'),
                )),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('没有可用缩略图，可按时间跳转'), findsOneWidget);
    expect(confirmed, isNull);
    await tester.tap(find.text('跳到这里'));
    await tester.pumpAndSettle();
    expect(confirmed, const Duration(seconds: 15));
  });
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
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

  for (final appearance in CinemaAppearance.values) {
    testWidgets(
        'close and tray failure use the selected ${appearance.name} glass',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues(
          {'cinema_appearance_v1': appearance.name});
      await tester.pumpWidget(CinemaAppearanceScope(
        child: MaterialApp(
          // Production's root Flutter theme is dark, even if the user
          // selected light glass in the appearance scope.
          theme: ThemeData.dark(),
          home: Scaffold(body: Builder(builder: (context) {
            return Column(children: [
              TextButton(
                onPressed: () => showWindowCloseOptions(context),
                child: const Text('close'),
              ),
              TextButton(
                onPressed: () => showWindowCloseFailure(context, blur: false),
                child: const Text('failed'),
              ),
            ]);
          })),
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> verifyDialog(String button, String title, String dismiss,
          {required bool blur}) async {
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        expect(find.byType(CinemaGlassDialog), findsOneWidget);
        final contentTheme = Theme.of(tester.element(find.text(title)));
        expect(contentTheme.brightness, appearance.palette.brightness);
        expect(contentTheme.colorScheme.primary, appearance.palette.accent);
        expect(
            find.byType(BackdropFilter), blur ? findsOneWidget : findsNothing);
        await tester.tap(find.text(dismiss));
        await tester.pumpAndSettle();
      }

      await verifyDialog('close', '关闭 Jellyfin Cinema', '取消', blur: true);
      await verifyDialog('failed', '无法缩到托盘', '确定', blur: false);
    });
  }
}

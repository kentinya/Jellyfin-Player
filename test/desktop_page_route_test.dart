import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/desktop_page_route.dart';

const _windows = TargetPlatformVariant({TargetPlatform.windows});

void main() {
  for (final detail in [false, true]) {
    testWidgets('Windows keeps the ${detail ? 'detail' : 'desktop'} page slide',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => pushDesktopPage<void>(
              context,
              (_) => const Scaffold(body: Text('新页面')),
              mediaDetail: detail,
            ),
            child: const Text('打开'),
          ),
        ),
      ));
      final slide = detail
          ? find.byKey(const ValueKey('desktop-detail-route-slide'))
          : find.descendant(
              of: find.byKey(const ValueKey('desktop-page-transition')),
              matching: find.byType(SlideTransition),
            );
      double offset() => detail
          ? tester.widget<FractionalTranslation>(slide).translation.dx
          : tester.widget<SlideTransition>(slide).position.value.dx;

      await tester.tap(find.text('打开'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(offset(), inExclusiveRange(0, detail ? 1 : .028));
      expect(find.text('新页面'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(offset(), 0);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(offset(), inExclusiveRange(0, detail ? 1 : .028));
      await tester.pumpAndSettle();
      expect(find.text('打开'), findsOneWidget);
      expect(find.text('新页面'), findsNothing);
    }, variant: _windows);
  }

  testWidgets('Windows dock highlight slides without changing size',
      (tester) async {
    var selected = CinemaTab.home;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: StatefulBuilder(builder: (context, setState) {
          return CinemaDock(
            layout: CinemaBrowseLayout.desktop,
            selected: selected,
            onSelect: (tab) => setState(() => selected = tab),
          );
        }),
      ),
    ));
    final highlight = find.byKey(const ValueKey('cinema-dock-highlight'));
    final size = tester.getSize(highlight);
    double offset() =>
        tester.widget<FractionalTranslation>(highlight).translation.dx;
    expect(offset(), 0);
    await tester.tap(find.text('资源库'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(offset(), inExclusiveRange(0, 1));
    expect(tester.getSize(highlight), size);
    await tester.pumpAndSettle();
    expect(offset(), 1);
  }, variant: _windows);
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/desktop_window_frame.dart';
import 'package:jellyfin_universal_player/fullscreen_controller.dart';

void main() {
  for (final hasCaption in [false, true]) {
    testWidgets(
        hasCaption
            ? 'optional caption follows the resized viewport'
            : 'captionless window keeps the page at the top without a gap',
        (tester) async {
      const windowed = Size(960, 600);
      const fullscreen = Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = windowed;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final chrome = ValueNotifier(const WindowChrome.settled(true));
      addTearDown(chrome.dispose);
      const caption = Key('window-caption');
      const drag = Key('window-drag');
      const footer = Key('windowed-footer');
      const page = Key('page');
      await tester.pumpWidget(MaterialApp(
        home: DesktopWindowFrame(
          chrome: chrome,
          caption: hasCaption ? const SizedBox(key: caption) : null,
          windowDragRegion: hasCaption ? null : const SizedBox(key: drag),
          footer: const SizedBox(key: footer, height: 20),
          child: const SizedBox.expand(key: page),
        ),
      ));

      final pageElement = tester.element(find.byKey(page));
      void expectWindowed() {
        expect(find.byKey(caption), hasCaption ? findsOneWidget : findsNothing);
        expect(find.byKey(drag), hasCaption ? findsNothing : findsOneWidget);
        expect(find.byKey(footer), findsOneWidget);
        final top = hasCaption ? desktopWindowCaptionHeight : 0.0;
        expect(tester.getTopLeft(find.byKey(page)), Offset(0, top));
        expect(tester.getSize(find.byKey(page)),
            Size(windowed.width, windowed.height - top - 20));
      }

      void expectFullscreen() {
        expect(find.byKey(caption), findsNothing);
        expect(find.byKey(drag), findsNothing);
        expect(find.byKey(footer), findsNothing);
        expect(tester.getTopLeft(find.byKey(page)), Offset.zero);
        expect(tester.getSize(find.byKey(page)), fullscreen);
      }

      expectWindowed();

      chrome.value = const WindowChrome.resizing(true, false, windowed);
      await tester.pump();
      expectWindowed();

      tester.view.physicalSize = fullscreen;
      await tester.pump();
      expectFullscreen();

      chrome.value = const WindowChrome.resizing(false, true, fullscreen);
      await tester.pump();
      expectFullscreen();

      tester.view.physicalSize = windowed;
      await tester.pump();
      expectWindowed();
      expect(tester.element(find.byKey(page)), same(pageElement));
    });
  }
}

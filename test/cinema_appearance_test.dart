import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/cinema_home_atmosphere.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/library_page.dart';
import 'package:jellyfin_universal_player/server_library_page.dart';
import 'package:jellyfin_universal_player/session_store.dart';

class _SavedLogin implements SessionStore {
  @override
  Future<SavedSession?> load() async => const SavedSession(
        serverUrl: 'https://example.test',
        userId: 'user',
        username: 'viewer',
        token: 'token',
      );

  @override
  Future<void> save(SavedSession session) async {}

  @override
  Future<void> clear() async {}
}

void main() {
  testWidgets('home artwork tints only the background in both appearances',
      (tester) async {
    final recorder = ui.PictureRecorder();
    const warm = Color(0xFFB38232);
    Canvas(recorder).drawColor(warm, BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(32, 32);
    picture.dispose();
    final sample = await tester.runAsync(() => sampleCinemaArtwork(image));
    image.dispose();

    expect(sample, warm);
    final dark =
        cinemaHomeShade(CinemaGlassPalette.dark, sample, highContrast: false);
    final light =
        cinemaHomeShade(CinemaGlassPalette.light, sample, highContrast: false);
    expect(dark.r, greaterThan(dark.b));
    expect(light.r, greaterThan(light.b));
    expect(dark.computeLuminance(), lessThan(.20));
    expect(light.computeLuminance(), greaterThan(.70));
    expect(cinemaHomeShade(CinemaGlassPalette.dark, sample, highContrast: true),
        Colors.black);
  });

  testWidgets('desktop applies and restores the chosen appearance',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});

    Future<void> launch() async {
      await tester.pumpWidget(CinemaAppearanceScope(
        child: MaterialApp(
          home: LibraryPage(
            api: JellyfinApi(client: MockClient((_) async {
              return http.Response('{"Items":[],"TotalRecordCount":0}', 200);
            })),
            sessionStore: _SavedLogin(),
            openMediaDetails: (_, __) => const SizedBox.shrink(),
            openVideo: (_, __) => const SizedBox.shrink(),
            playMusic: (_, __, ___) {},
            stopMusic: () async {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Brightness appearanceOf(Finder finder) =>
        Theme.of(tester.element(finder)).brightness;
    final dock = find.byType(CinemaDock);
    Future<void> openTab(Finder control, String tab) async {
      await tester.tap(control);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 55));
      final transition = find.byKey(ValueKey('desktop-tab-enter-$tab'));
      expect(tester.widget<FadeTransition>(transition).opacity.value,
          inExclusiveRange(.8, 1));
      expect(
          tester
              .widget<SlideTransition>(
                find
                    .descendant(
                        of: transition, matching: find.byType(SlideTransition))
                    .first,
              )
              .position
              .value
              .dy,
          inExclusiveRange(0, .014));
      await tester.pumpAndSettle();
    }

    await launch();
    expect(appearanceOf(dock), Brightness.dark);
    expect(find.descendant(of: dock, matching: find.byType(BackdropFilter)),
        findsOneWidget);

    await openTab(find.byTooltip('设置'), 'settings');
    await tester.tap(find.text('外观主题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色 · 晨雾玻璃'));
    await tester.pumpAndSettle();
    expect(appearanceOf(find.widgetWithText(AppBar, '设置')), Brightness.light);
    await openTab(find.byKey(const ValueKey('library-home')), 'home');
    expect(appearanceOf(dock), Brightness.light);
    expect(appearanceOf(find.byType(ServerSwitcher)), Brightness.light);

    await openTab(
        find.byKey(const ValueKey('desktop-library-dock')), 'libraries');
    expect(appearanceOf(find.widgetWithText(AppBar, '资源库')), Brightness.light);
    final server =
        find.byKey(const ValueKey('server-card-https://example.test'));
    expect(server, findsOneWidget);
    expect(find.descendant(of: server, matching: find.byType(BackdropFilter)),
        findsNothing);
    await openTab(find.byTooltip('搜索'), 'search');
    expect(find.widgetWithText(AppBar, '搜索'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await launch();
    expect(appearanceOf(dock), Brightness.light);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观主题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色 · 午夜玻璃'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-home')));
    await tester.pumpAndSettle();
    expect(appearanceOf(dock), Brightness.dark);
  });

  testWidgets('home keeps its tint while new server artwork is decoding',
      (tester) async {
    late CinemaHomeTintSink publish;
    late BuildContext backdropContext;
    final atmosphere = find.byType(CinemaHomeAtmosphere);
    Future<void> useServer(String server) => tester.pumpWidget(MaterialApp(
          home: CinemaHomeAtmosphere(
            source: server,
            child: Builder(builder: (context) {
              backdropContext = context;
              publish = CinemaHomeAtmosphere.sinkOf(context)!;
              return const SizedBox.expand();
            }),
          ),
        ));
    Color? color() => (tester
            .widget<AnimatedContainer>(find.descendant(
                of: atmosphere, matching: find.byType(AnimatedContainer)))
            .decoration as BoxDecoration)
        .color;
    Color tint(Color? sample) =>
        cinemaHomeShade(CinemaGlassPalette.of(backdropContext), sample,
            highContrast: false);
    const warm = Color(0xFFB38232);
    const cool = Color(0xFF1775A1);

    await useServer('first');
    publish('old artwork', warm, release: false);
    await tester.pumpAndSettle();
    expect(color(), tint(warm));

    await useServer('second');
    publish('old artwork', null, release: true);
    publish('new artwork', null, release: false);
    await tester.pump(const Duration(milliseconds: 280));
    expect(color(), tint(warm));
    publish('new artwork', cool, release: false);
    await tester.pumpAndSettle();
    expect(color(), tint(cool));

    await useServer('no artwork');
    await tester.pump(const Duration(milliseconds: 710));
    await tester.pumpAndSettle();
    expect(color(), tint(null));
  });

  testWidgets('glass keeps the surface but disables blur in high contrast',
      (tester) async {
    Future<void> pump({required bool highContrast}) async {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(highContrast: highContrast),
          child: const Scaffold(
            body: Center(
              child: CinemaGlassPane(blur: true, child: Text('导航')),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await pump(highContrast: false);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await pump(highContrast: true);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('导航'), findsOneWidget);
  });
}

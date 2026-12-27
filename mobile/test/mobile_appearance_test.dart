import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_cinema_mobile/mobile_home.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/home_featured_banner.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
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
  testWidgets(
      'light theme follows browsing, settings transitions, details and playback',
      (tester) async {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final saved = <String, String>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (call.method == 'write') saved[key] = args['value'] as String;
      return call.method == 'read' ? saved[key] : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.padding = const FakeViewPadding(top: 28);
    tester.view.viewPadding = const FakeViewPadding(top: 28);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    const capture = ValueKey('mobile-appearance-frame');
    await tester.pumpWidget(RepaintBoundary(
      key: capture,
      child: MobileApp(
        sessions: _SavedLogin(),
        playbackBuilder: (_, item) =>
            Scaffold(body: Center(child: Text('播放：${item.name}'))),
        api: JellyfinApi(
          client: MockClient((request) async => http.Response(
              request.url.queryParameters.containsKey('SearchTerm')
                  ? '{"Items":[{"Id":"movie","Name":"主题测试影片","Type":"Movie"}],"TotalRecordCount":1}'
                  : '{"Items":[],"TotalRecordCount":0}',
              200,
              headers: {'content-type': 'application/json; charset=utf-8'})),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Brightness appearanceOf(Finder finder) =>
        Theme.of(tester.element(finder)).brightness;
    Future<void> expectFlatHomeTop(Color canvas) async {
      final avatar = find.byType(MobileServerAvatar);
      final glass =
          find.descendant(of: avatar, matching: find.byType(CinemaGlassPane));
      expect(tester.getSize(avatar), const Size(44, 44));
      expect(tester.getRect(glass), const Rect.fromLTWH(16, 37, 38, 38));
      expect(tester.widget<CinemaGlassPane>(glass).shadow, isFalse);
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      await tester.runAsync(() async {
        final image = boundary.toImageSync();
        try {
          final bytes =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final expected = (canvas.toARGB32() << 8 & 0xFFFFFFFF) | 0xFF;
          // The empty home has the same background above and below the inset.
          for (final y in [5, 26, 28, 45]) {
            expect(bytes.getUint32((y * image.width + 180) * 4), expected);
          }
        } finally {
          image.dispose();
        }
      });
    }

    AppBar tabBar(String title) =>
        tester.widget<AppBar>(find.widgetWithText(AppBar, title));
    expect(appearanceOf(find.byType(CinemaDock)), Brightness.dark);
    await expectFlatHomeTop(CinemaGlassPalette.dark.canvas);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观主题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色 · 晨雾玻璃'));
    await tester.pumpAndSettle();

    expect(appearanceOf(find.widgetWithText(AppBar, '设置')), Brightness.light);
    expect(tabBar('设置').toolbarHeight, 56);
    expect(saved.values, contains('light'));
    final bars = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first)
        .value;
    expect(bars.statusBarColor, Colors.transparent);
    expect(bars.statusBarIconBrightness, Brightness.dark);
    expect(bars.systemStatusBarContrastEnforced, isFalse);

    for (final child in ['视频输出设置', '视频缓存', '高级音频']) {
      await tester.tap(find.text(child));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final slide = find.byKey(const ValueKey('mobile-page-transition'));
      final opacity = tester.widget<FadeTransition>(slide).opacity.value;
      expect(opacity, inExclusiveRange(0, 1));
      final appBar = find.widgetWithText(AppBar, child);
      expect(appearanceOf(appBar), Brightness.light);
      expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
      if (child == '视频输出设置') {
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        await tester.runAsync(() async {
          final image = boundary.toImageSync();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
            // The left edge exposed by the incoming slide must still paint
            // the previous settings page, rather than a black/default frame.
            expect(bytes.getUint32((360 * image.width + 2) * 4), 0xF5F5F7FF);
          } finally {
            image.dispose();
          }
        });
      }
      await tester.pumpAndSettle();
      if (child == '视频输出设置') {
        expect(find.byType(CinemaSettingsGroup), findsNWidgets(3));
        expect(find.byType(SwitchListTile), findsNWidgets(3));
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('mobile-home-dock')));
    await tester.pumpAndSettle();
    expect(appearanceOf(find.byType(CinemaDock)), Brightness.light);
    await expectFlatHomeTop(CinemaGlassPalette.light.canvas);
    await tester.tap(find.byKey(const ValueKey('mobile-library-more')));
    await tester.pumpAndSettle();
    expect(appearanceOf(find.widgetWithText(AppBar, '资源库')), Brightness.light);
    expect(tabBar('资源库').toolbarHeight, 56);
    expect(find.byTooltip('添加 Jellyfin 服务器'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(tabBar('搜索').toolbarHeight, 56);
    await tester.enterText(find.byType(TextField), '主题');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-item-movie')));
    await tester.pumpAndSettle();
    final detail = find.widgetWithText(AppBar, '主题测试影片');
    expect(appearanceOf(detail), Brightness.light);
    expect(find.text('媒体规格'), findsOneWidget);
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(appearanceOf(find.text('播放：主题测试影片')), Brightness.light);
  });

  testWidgets('featured art draws behind the status bar without a strip',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.padding = const FakeViewPadding(top: 28);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    final api = JellyfinApi()
      ..restoreSession(
          serverUrl: 'https://example.test',
          savedToken: 'token',
          savedUserId: 'user',
          savedUsername: 'viewer');
    addTearDown(api.dispose);
    final art =
        MemoryImage(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1Pe'
            'AAAADElEQVR4nGMwaDkFAAJmAX/+3OX+AAAAAElFTkSuQmCC'));
    final theme = CinemaGlassPalette.light.theme;
    await tester.pumpWidget(MaterialApp(theme: theme, home: const Scaffold()));
    await tester.runAsync(
        () => precacheImage(art, tester.element(find.byType(Scaffold))));
    const capture = ValueKey('featured-test-frame');
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: RepaintBoundary(
          key: capture,
          child: HomeFeaturedBanner(
            api: api,
            layout: CinemaBrowseLayout.phone,
            items: const [
              JellyfinItem(id: 'poster', name: '海报', type: 'Movie')
            ],
            quickPlayId: null,
            preferPoster: true,
            artwork: (_) => art,
            onOpen: (_) {},
            onPlay: (_) {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final region = find.byKey(const ValueKey('featured-system-bar'));
    expect(tester.getRect(region), const Rect.fromLTWH(0, 0, 360, 28));
    final bars =
        tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(region).value;
    expect(bars.statusBarColor, Colors.transparent);
    expect(bars.statusBarIconBrightness, Brightness.light);
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
    await tester.runAsync(() async {
      final image = boundary.toImageSync();
      try {
        final bytes =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final before = (27 * image.width + 180) * 4;
        final after = (28 * image.width + 180) * 4;
        for (var channel = 0; channel < 3; channel++) {
          expect(bytes.getUint8(before + channel),
              closeTo(bytes.getUint8(after + channel), 1));
        }
        expect(bytes.getUint8(before + 2), lessThan(230));
      } finally {
        image.dispose();
      }
    });
  });
}

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/desktop_settings_page.dart';
import 'package:jellyfin_universal_player/playback_preferences.dart';

void main() {
  testWidgets('a light settings child slides over the live previous page',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'cinema_appearance_v1': 'light'});
    const capture = ValueKey('desktop-settings-frame');
    await tester.pumpWidget(RepaintBoundary(
      key: capture,
      child: CinemaAppearanceScope(
        child: MaterialApp(
          home: DesktopSettingsPage(windows: true, onSignOut: () async {}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视频音频输出'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    final slide = find.byKey(const ValueKey('desktop-page-transition'));
    expect(tester.widget<FadeTransition>(slide).opacity.value,
        inExclusiveRange(0, 1));
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
    final page = find.widgetWithText(AppBar, '视频音频输出');
    expect(Theme.of(tester.element(page)).brightness, Brightness.light);
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
    await tester.runAsync(() async {
      final image = boundary.toImageSync();
      try {
        final bytes =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        expect(bytes.getUint32((280 * image.width + 2) * 4), 0xF5F5F7FF);
      } finally {
        image.dispose();
      }
    });
    await tester.pumpAndSettle();
    expect(find.byType(CinemaSettingsGroup), findsOneWidget);
  });

  testWidgets('Windows cache and audio settings are separate routes',
      (tester) async {
    final cache = PlaybackPreferences.videoCacheMiB;
    final mode = PlaybackPreferences.videoAudioAccess;
    final passthrough = PlaybackPreferences.videoHdmiPassthrough;
    addTearDown(() {
      PlaybackPreferences.videoCacheMiB = cache;
      PlaybackPreferences.videoAudioAccess = mode;
      PlaybackPreferences.videoHdmiPassthrough = passthrough;
    });

    await tester.pumpWidget(MaterialApp(
      home: DesktopSettingsPage(windows: true, onSignOut: () async {}),
    ));
    await tester.tap(find.text('高码率缓存'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '高码率缓存'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.enterText(find.byType(TextFormField), '1025');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入 1–1024 的整数'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '1024');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
    expect(PlaybackPreferences.videoCacheMiB, 1024);
    expect(find.text('1024 MiB'), findsOneWidget);
    await tester.tap(find.text('高码率缓存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(PlaybackPreferences.videoCacheMiB, isNull);

    await tester.tap(find.text('视频音频输出'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '视频音频输出'), findsOneWidget);
    await tester.tap(find.text(VideoAudioAccess.exclusive.label));
    expect(PlaybackPreferences.videoAudioAccess, VideoAudioAccess.exclusive);
    expect(PlaybackPreferences.videoHdmiPassthrough, passthrough);
    await tester.tap(find.byType(SwitchListTile));
    expect(PlaybackPreferences.videoHdmiPassthrough, !passthrough);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '设置'), findsOneWidget);
  });
}

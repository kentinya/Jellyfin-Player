import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/desktop_settings_page.dart';
import 'package:jellyfin_universal_player/playback_preferences.dart';

void main() {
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

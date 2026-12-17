import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_status.dart';

void main() {
  Future<void> render(
    WidgetTester tester, {
    bool loading = true,
    bool recovering = true,
    bool reconnecting = true,
    String? error,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MobileVideoStatus(
          hidePicture: false,
          error: error,
          loading: loading,
          hasSource: true,
          recovering: recovering,
          reconnecting: reconnecting,
          connectionTakingLong: false,
        ),
      ),
    ),
  );

  testWidgets(
    'loading and both recovery states share one status without a spinner',
    (t) async {
      await render(t);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('连接恢复中…'), findsOneWidget);
      expect(find.text('正在加载视频…'), findsNothing);
    },
  );

  testWidgets(
    'an error replaces the loading status even during network recovery',
    (t) async {
      await render(t, error: '未收到视频画面');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('未收到视频画面'), findsOneWidget);
      expect(find.text('连接恢复中…'), findsNothing);
    },
  );

  testWidgets('ready playback removes status', (t) async {
    await render(t, loading: false, recovering: false, reconnecting: false);
    expect(find.byType(Text), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}

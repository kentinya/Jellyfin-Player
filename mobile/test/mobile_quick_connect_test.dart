import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

class _MemorySessions implements SessionStore {
  SavedSession? saved;
  @override
  Future<SavedSession?> load() async => saved;
  @override
  Future<void> save(SavedSession session) async => saved = session;
  @override
  Future<void> clear() async => saved = null;
}

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> _loginScreen(
  WidgetTester tester,
  JellyfinApi api,
  _MemorySessions sessions,
  String server,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MobileApp(api: api, sessions: sessions));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, server);
  await tester.pump();
  await tester.tap(find.text('快速连接'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('quick connect waits, then accepts and saves the approved user',
      (tester) async {
    var polls = 0;
    final calls = <String>[];
    final api = JellyfinApi(
      deviceLabel: 'Android',
      client: MockClient((req) async {
        calls.add(req.url.path);
        expect(req.url.scheme, 'https');
        switch (req.url.path) {
          case '/jf/QuickConnect/Initiate':
            expect(req.headers['authorization'], contains('Device="Android"'));
            return _json({'Code': '123456', 'Secret': 'test-secret'});
          case '/jf/QuickConnect/Connect':
            expect(req.url.queryParameters['secret'], 'test-secret');
            return _json({'Authenticated': ++polls >= 2});
          case '/jf/Users/AuthenticateWithQuickConnect':
            expect(jsonDecode(req.body), {'Secret': 'test-secret'});
            return _json({
              'AccessToken': 'test-token',
              'User': {'Id': 'test-user', 'Name': '已授权用户'},
            });
          default:
            return _json({'Items': []});
        }
      }),
    );
    final sessions = _MemorySessions();
    await _loginScreen(tester, api, sessions, 'https://example.test/jf');
    expect(find.text('123456'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('等待授权…'), findsOneWidget);
    expect(sessions.saved, isNull);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('mobile-cinema-dock-phone')), findsOneWidget);
    expect(sessions.saved?.username, '已授权用户');
    expect(sessions.saved?.serverUrl, 'https://example.test/jf');
    expect(sessions.saved?.token, 'test-token');
    expect(calls.where((p) => p.endsWith('AuthenticateWithQuickConnect')),
        hasLength(1));
  });

  testWidgets('cancelled code stops polling and password login stays available',
      (tester) async {
    final calls = <String>[];
    final api = JellyfinApi(
      client: MockClient((req) async {
        calls.add(req.url.path);
        return _json({'Code': '123456', 'Secret': 'test-secret'});
      }),
    );
    final sessions = _MemorySessions();
    await _loginScreen(tester, api, sessions, 'https://example.test');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(calls, ['/QuickConnect/Initiate']);
    expect(find.text('登录'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));
    expect(sessions.saved, isNull);
  });

  testWidgets('quick connect rejects cleartext before calling the server',
      (tester) async {
    final api = JellyfinApi(
      client: MockClient((_) async {
        fail('No request is allowed for the HTTP URL');
      }),
    );
    await _loginScreen(tester, api, _MemorySessions(), 'http://example.test');
    expect(find.textContaining('请输入 HTTPS 服务器地址'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });
}

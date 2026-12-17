import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/library_page.dart';
import 'package:jellyfin_universal_player/session_store.dart';

const _session = SavedSession(
  serverUrl: 'https://example.test/jellyfin',
  token: 'token',
  userId: 'user-id',
  username: 'River',
);

class _MemoryStore implements SessionStore {
  SavedSession? saved = _session;
  int clears = 0;

  @override
  Future<SavedSession?> load() async => saved;
  @override
  Future<void> save(SavedSession value) async => saved = value;
  @override
  Future<void> clear() async {
    clears++;
    saved = null;
  }
}

JellyfinApi _api(http.Client client) => JellyfinApi(client: client)
  ..restoreSession(
    serverUrl: _session.serverUrl,
    savedToken: _session.token,
    savedUserId: _session.userId,
    savedUsername: _session.username,
  );

http.Response _emptyItems() =>
    http.Response('{"Items": [], "TotalRecordCount": 0}', 200);

Future<void> _launch(
  WidgetTester tester,
  JellyfinApi api,
  SessionStore store, {
  GlobalKey<NavigatorState>? navigator,
  Future<void> Function()? stopMusic,
}) async {
  await tester.binding.setSurfaceSize(const Size(1100, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      home: LibraryPage(
        api: api,
        sessionStore: store,
        openMediaDetails: (_, __) => const SizedBox.shrink(),
        openVideo: (_, __) => const SizedBox.shrink(),
        playMusic: (_, __, ___) {},
        stopMusic: stopMusic ?? () async {},
      ),
    ),
  );
  await tester.pump();
}

void main() {
  test('device ID persists across store instances, independently of logout',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    const first = SecureSessionStore();
    final deviceId = await first.loadOrCreateDeviceId();
    expect(deviceId, matches(RegExp(r'^[a-f0-9]{32}$')));
    await first.save(_session);
    await first.clear();
    const restarted = SecureSessionStore();
    expect(await restarted.load(), isNull);
    expect(await restarted.loadOrCreateDeviceId(), deviceId);
    final api = JellyfinApi()..useStoredDeviceId(deviceId);
    addTearDown(api.dispose);
    expect(api.headers['Authorization'], contains('DeviceId="$deviceId"'));
  });

  test(
      'remote logout POSTs with session identity and does not follow redirects',
      () async {
    var calls = 0;
    final api = _api(MockClient((request) async {
      calls++;
      expect(request.url.path, '/jellyfin/Sessions/Logout');
      expect(request.method, 'POST');
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], contains('Token="token"'));
      return http.Response('', 204);
    }));
    addTearDown(api.dispose);
    await api.logoutRemote();
    expect(calls, 1);
  });

  test('403 does not revoke or signal authentication expiration', () async {
    final api = _api(MockClient((_) async => http.Response('', 403)));
    addTearDown(api.dispose);
    api.onSessionExpired = () => fail('403 is not evidence of expiration');
    await expectLater(
        api.fetchItems(),
        throwsA(isA<JellyfinApiException>()
            .having((error) => error.statusCode, 'status', 403)
            .having(
                (error) => error.isAuthenticationFailure, 'expired', isFalse)));
    expect(api.token, _session.token);
  });

  test('late 401 from an old session cannot invalidate a new login', () async {
    final oldRequest = Completer<http.Response>();
    final api = _api(MockClient((_) => oldRequest.future));
    addTearDown(api.dispose);
    api.onSessionExpired = () => fail('late 401 must be ignored');
    final pending = api.fetchItems();
    api.restoreSession(
      serverUrl: _session.serverUrl,
      savedToken: 'replacement',
      savedUserId: _session.userId,
      savedUsername: _session.username,
    );
    oldRequest.complete(http.Response('', 401));
    await expectLater(pending, throwsA(isA<JellyfinApiException>()));
    expect(api.token, 'replacement');
  });

  for (final denied in [true, false]) {
    testWidgets(
        'auto restore retains token after ${denied ? '403' : 'offline'} and retries',
        (tester) async {
      final store = _MemoryStore();
      var available = false;
      final api = JellyfinApi(client: MockClient((req) async {
        if (available) return _emptyItems();
        if (denied) return http.Response('Forbidden', 403);
        throw http.ClientException('offline', req.url);
      }));
      await _launch(tester, api, store);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(store.saved, _session);
      expect(store.clears, 0);
      expect(api.token, isNull);
      available = true;
      await tester.tap(find.text('重试自动登录'));
      await tester.pumpAndSettle();
      expect(find.text('重试自动登录'), findsNothing);
      expect(find.text('连接 Jellyfin'), findsNothing);
      expect(api.token, _session.token);
    });
  }

  for (final logoutStatus in [204, 403]) {
    testWidgets(
        'logout button calls server and clears local session (HTTP $logoutStatus)',
        (tester) async {
      final store = _MemoryStore();
      var calls = 0;
      final api = JellyfinApi(client: MockClient((req) async {
        if (req.url.path.endsWith('/Sessions/Logout')) {
          calls++;
          expect(req.method, 'POST');
          expect(req.headers['authorization'], contains('Token="token"'));
          return http.Response('', logoutStatus);
        }
        return _emptyItems();
      }));
      await _launch(tester, api, store);
      await tester.pumpAndSettle();
      await tester.tap(find.text('example.test').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('退出登录'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(store.clears, 1);
      expect(api.token, isNull);
      expect(find.text('连接 Jellyfin'), findsOneWidget);
      expect(find.textContaining('未能确认服务器登出'),
          logoutStatus == 403 ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('startup 401 clears saved token and asks for login',
      (tester) async {
    final store = _MemoryStore();
    final api =
        JellyfinApi(client: MockClient((_) async => http.Response('', 401)));
    await _launch(tester, api, store);
    await tester.pumpAndSettle();
    expect(store.clears, 1);
    expect(find.text('登录已失效，请重新登录。'), findsOneWidget);
    expect(find.text('重试自动登录'), findsNothing);
  });

  testWidgets('runtime 401 returns to login from a child route',
      (tester) async {
    final store = _MemoryStore();
    final navigator = GlobalKey<NavigatorState>();
    var stopped = 0;
    var expired = false;
    final api = JellyfinApi(
        client: MockClient(
            (_) async => expired ? http.Response('', 401) : _emptyItems()));
    await _launch(tester, api, store, navigator: navigator,
        stopMusic: () async {
      stopped++;
    });
    await tester.pumpAndSettle();
    unawaited(navigator.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('电影详情'))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('电影详情'), findsOneWidget);
    expired = true;
    await expectLater(api.fetchItems(), throwsA(isA<JellyfinApiException>()));
    await tester.pumpAndSettle();
    expect(find.text('电影详情'), findsNothing);
    expect(find.text('登录已失效，请重新登录。'), findsOneWidget);
    expect(stopped, 1);
    expect(store.clears, 1);
    expect(api.token, isNull);
  });
}

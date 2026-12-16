import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/library_page.dart';
import 'package:jellyfin_universal_player/session_store.dart';

http.Response json(Object body, {int status = 200}) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

const challengeBody = {
  'Code': '012345',
  'Secret': 'temporary-secret',
  'Authenticated': false,
};
const authBody = {
  'AccessToken': 'test-token',
  'User': {'Id': 'test-id', 'Name': 'River'},
};

class _Store implements SessionStore {
  SavedSession? saved;
  int clearCount = 0;

  @override
  Future<SavedSession?> load() async => null;

  @override
  Future<void> save(SavedSession value) async => saved = value;

  @override
  Future<void> clear() async {
    clearCount++;
    saved = null;
  }
}

Widget screen(JellyfinApi api, SessionStore store) => MaterialApp(
      home: LibraryPage(
        api: api,
        sessionStore: store,
        openMediaDetails: (_, __) => const SizedBox.shrink(),
        openVideo: (_, __) => const SizedBox.shrink(),
        playMusic: (_, __, ___) {},
        stopMusic: () async {},
      ),
    );

Future<void> _openQuick(
  WidgetTester tester,
  JellyfinApi api,
  _Store store,
) async {
  await tester.binding.setSurfaceSize(const Size(1100, 840));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(screen(api, store));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byType(TextField).first,
    'https://example.test/jellyfin/',
  );
  await tester.tap(find.text('快速连接'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Quick Connect waits for approval, then saves the authorized account',
    (tester) async {
      int polls = 0, redemptions = 0;
      final store = _Store();
      final api = JellyfinApi(
        deviceId: 'desktop-test',
        client: MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/Initiate')) {
            expect(req.method, 'POST');
            expect(path, '/jellyfin/QuickConnect/Initiate');
            final identity =
                req.headers['Authorization'] ?? req.headers['authorization'];
            expect(identity, contains('DeviceId="desktop-test"'));
            expect(identity, isNot(contains('Token=')));
            return json(challengeBody);
          }
          if (path.endsWith('/Connect')) {
            expect(req.method, 'GET');
            expect(req.url.queryParameters['secret'], 'temporary-secret');
            return json({'Authenticated': ++polls >= 2});
          }
          if (path.endsWith('/AuthenticateWithQuickConnect')) {
            redemptions++;
            expect(req.method, 'POST');
            expect(
              req.url.path,
              '/jellyfin/Users/AuthenticateWithQuickConnect',
            );
            expect(jsonDecode(req.body), {'Secret': 'temporary-secret'});
            return json(authBody);
          }
          return json({'Items': [], 'TotalRecordCount': 0});
        }),
      );
      await _openQuick(tester, api, store);
      expect(find.text('012345'), findsOneWidget);
      expect(find.text('temporary-secret'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(polls, 1);
      expect(store.saved, isNull);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(polls, 2);
      expect(redemptions, 1);
      expect(store.saved?.token, 'test-token');
      expect(store.saved?.username, 'River');
      expect(store.saved?.serverUrl, 'https://example.test/jellyfin');
      expect(find.byKey(const ValueKey('library-home')), findsOneWidget);
    },
  );

  testWidgets('cancelling during approval never applies a late token', (
    tester,
  ) async {
    final store = _Store();
    final response = Completer<http.Response>();
    int redeem = 0;
    final api = JellyfinApi(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/Initiate')) return json(challengeBody);
        if (req.url.path.endsWith('/Connect')) {
          return json({'Authenticated': true});
        }
        if (req.url.path.endsWith('/AuthenticateWithQuickConnect')) {
          redeem++;
          return response.future;
        }
        return json({'Items': []});
      }),
    );
    await _openQuick(tester, api, store);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(redeem, 1);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    response.complete(json(authBody));
    await tester.pumpAndSettle();
    expect(api.token, isNull);
    expect(store.saved, isNull);
    expect(find.text('连接 Jellyfin'), findsOneWidget);
  });

  testWidgets('expired code offers regeneration without password changes', (
    tester,
  ) async {
    int starts = 0;
    final api = JellyfinApi(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/Initiate')) {
          return json({
            ...challengeBody,
            'Code': ++starts == 1 ? '012345' : '654321',
          });
        }
        return http.Response('', 404);
      }),
    );
    await _openQuick(tester, api, _Store());
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('连接码已失效，请重新生成'), findsOneWidget);
    await tester.tap(find.text('重新生成'));
    await tester.pumpAndSettle();
    expect(find.text('654321'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('disabled Quick Connect keeps ordinary login available', (
    tester,
  ) async {
    final api = JellyfinApi(
      client: MockClient(
        (_) async => http.Response('Quick connect is disabled', 401),
      ),
    );
    await _openQuick(tester, api, _Store());
    expect(find.text('服务器未启用快速连接，请使用账号密码登录'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, '连接 Jellyfin'),
          )
          .onPressed,
      isNotNull,
    );
  });

  test(
    'server redirects and address changes cannot move a challenge',
    () async {
      int hits = 0;
      final api = JellyfinApi(
        client: MockClient((req) async {
          hits++;
          expect(req.followRedirects, isFalse);
          if (hits == 1) {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://another.test'},
            );
          }
          return json(challengeBody);
        }),
      )..setServer('https://example.test');
      addTearDown(api.dispose);
      await expectLater(
        api.beginQuickConnect(),
        throwsA(isA<JellyfinApiException>()),
      );
      final challenge = await api.beginQuickConnect();
      api.setServer('https://another.test');
      await expectLater(
        api.isQuickConnectApproved(challenge),
        throwsA(isA<JellyfinApiException>()),
      );
      expect(hits, 2);
    },
  );
}

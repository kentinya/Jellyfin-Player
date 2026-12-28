import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_cinema_mobile/mobile_home.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

const _first = SavedSession(
  serverUrl: 'https://first.test/jf',
  userId: 'first-user',
  username: 'First account',
  token: 'first-token',
  serverName: 'First server',
);

class _Store implements ServerSessionStore {
  SavedServers value = SavedServers([_first], _first.serverUrl);

  @override
  Future<SavedServers> loadServers() async => value;
  @override
  Future<void> saveServers(SavedServers saved) async => value = saved;
  @override
  Future<SavedSession?> load() async => value.active;
  @override
  Future<void> save(SavedSession session) => throw UnimplementedError();
  @override
  Future<void> clear() => throw UnimplementedError();
}

class _CloseTrackingClient extends MockClient {
  _CloseTrackingClient(super.fn);

  int closeCalls = 0;

  @override
  void close() {
    closeCalls++;
    super.close();
  }
}

void main() {
  for (final switchServer in [false, true]) {
    testWidgets(
        'Android leaves the injected client open on unmount '
        '${switchServer ? 'after switching servers' : 'without switching'}',
        (tester) async {
      const second = SavedSession(
        serverUrl: 'https://second.test/jf',
        userId: 'second-user',
        username: 'Second account',
        token: 'second-token',
        serverName: 'Second server',
      );
      final store = _Store()
        ..value = SavedServers([_first, second], _first.serverUrl);
      final client = _CloseTrackingClient((request) async {
        if (request.url.path.endsWith('/Images/Primary')) {
          return http.Response('', 404);
        }
        return http.Response('{"Items":[],"TotalRecordCount":0}', 200);
      });
      final api = JellyfinApi(client: client);
      addTearDown(api.dispose);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MobileApp(api: api, sessions: store));
      await tester.pumpAndSettle();
      expect(api.token, _first.token);

      if (switchServer) {
        await tester.tap(find.byTooltip('切换 Jellyfin 服务器'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Second server'));
        await tester.pumpAndSettle();
        expect(store.value.active?.serverUrl, second.serverUrl);
        expect(api.token, isNull);
        expect(client.closeCalls, 0);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(api.onSessionExpired, isNull);
      expect(client.closeCalls, 0);
    });
  }

  testWidgets(
      'Android switches between saved servers and handles an expired target',
      (tester) async {
    final store = _Store();
    var firstExpired = false;
    var logins = 0;
    final requests = <(String, String)>[];
    JellyfinApi makeApi() => JellyfinApi(
          client: MockClient((request) async {
            final first = request.url.host == 'first.test';
            final auth = request.headers['authorization']!;
            if (request.url.path.endsWith('/AuthenticateByName')) {
              expect(first, isFalse);
              expect(auth, isNot(contains('Token=')));
              logins++;
              return http.Response(
                  jsonEncode({
                    'AccessToken': 'second-token',
                    'User': {'Id': 'second-user'},
                    'ServerName': 'Second server',
                  }),
                  200);
            }
            requests.add((request.url.host, request.url.path));
            expect(auth, contains(first ? 'first-token' : 'second-token'));
            if (first && firstExpired) return http.Response('', 401);
            if (request.url.path.endsWith('/Images/Primary')) {
              expect(
                request.url.path,
                '/jf/Users/${first ? 'first-user' : 'second-user'}/Images/Primary',
              );
              return first
                  ? http.Response.bytes(
                      base64Decode(
                          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1Pe'
                          'AAAADElEQVR4nGMwaDkFAAJmAX/+3OX+AAAAAElFTkSuQmCC'),
                      200,
                      headers: {'content-type': 'image/png'},
                    )
                  : http.Response('', 404);
            }
            final isViews = request.url.path.endsWith('/UserViews');
            return http.Response(
                jsonEncode({
                  'Items': [
                    if (isViews)
                      {
                        'Id': 'same-library-id',
                        'Name': first ? 'First films' : 'Second films',
                        'CollectionType': 'movies',
                      },
                  ],
                  'TotalRecordCount': isViews ? 1 : 0,
                }),
                200);
          }),
        );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> launch() async {
      await tester.pumpWidget(MobileApp(api: makeApi(), sessions: store));
      await tester.pumpAndSettle();
    }

    final avatar = find.byType(MobileServerAvatar);
    final avatarImage =
        find.descendant(of: avatar, matching: find.byType(Image));

    await launch();
    expect(find.text('First server'), findsNothing);
    expect(tester.getSize(avatar), const Size(44, 44));
    expect(avatarImage, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-library-more')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '资源库'), findsOneWidget);
    await tester.tap(find.byTooltip('添加 Jellyfin 服务器'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final expand = find.byKey(const ValueKey('desktop-server-login-expand'));
    expect(tester.widget<ScaleTransition>(expand).scale.value,
        allOf(greaterThan(.78), lessThan(1)));
    await tester.pumpAndSettle();
    expect(tester.widget<ScaleTransition>(expand).scale.value, 1);
    final fields = find.byType(TextField);
    final panel = find.descendant(
        of: find.byType(Dialog), matching: find.byType(CinemaGlassPane));
    expect(tester.getSize(panel).width, 354);
    expect(tester.getSize(fields.first).height, greaterThanOrEqualTo(52));
    expect(
        tester.getTopLeft(fields.at(1)).dy -
            tester.getBottomLeft(fields.at(0)).dy,
        greaterThanOrEqualTo(14));
    expect(
        tester.getTopLeft(fields.at(2)).dy -
            tester.getBottomLeft(fields.at(1)).dy,
        greaterThanOrEqualTo(14));
    await tester.enterText(fields.at(0), 'https://second.test/jf');
    await tester.enterText(fields.at(1), 'Second account');
    await tester.enterText(fields.at(2), 'password');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();

    expect(find.text('Second server'), findsNothing);
    expect(
        find.descendant(
            of: avatar, matching: find.byIcon(Icons.person_rounded)),
        findsOneWidget);
    expect(avatarImage, findsNothing);
    expect(find.text('First films'), findsNothing);
    expect(store.value.servers, hasLength(2));
    expect(store.value.active?.serverUrl, 'https://second.test/jf');
    expect(logins, 1);

    firstExpired = true;
    await tester.tap(find.byTooltip('切换 Jellyfin 服务器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('First server'));
    await tester.pumpAndSettle();
    expect(find.text('重新登录此服务器'), findsOneWidget);
    expect(tester.widget<TextField>(fields.at(0)).controller!.text,
        _first.serverUrl);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(avatar.hitTestable(), findsOneWidget);
    expect(store.value.active?.serverUrl, 'https://second.test/jf');

    firstExpired = false;
    await tester.tap(find.byTooltip('切换 Jellyfin 服务器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理资源库'));
    await tester.pumpAndSettle();
    expect(Navigator.of(tester.element(find.byType(AppBar))).canPop(), isFalse);
    final first =
        find.byKey(const ValueKey('server-card-https://first.test/jf'));
    final second =
        find.byKey(const ValueKey('server-card-https://second.test/jf'));
    expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
    expect(tester.getTopLeft(first).dx, lessThan(tester.getTopLeft(second).dx));
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '资源库'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('mobile-library-more')));
    await tester.pumpAndSettle();
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(avatarImage, findsOneWidget);
    expect(find.text('Second films'), findsNothing);
    expect(store.value.active?.serverUrl, 'https://first.test/jf');
    expect(logins, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    requests.clear();
    await launch();
    expect(avatarImage, findsOneWidget);
    expect(requests, contains(('first.test', '/jf/UserViews')));
    expect(requests.any((request) => request.$1 == 'second.test'), isFalse);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出'));
    await tester.pumpAndSettle();
    expect(store.value.active, isNull);
    expect(store.value.servers.single.serverUrl, 'https://second.test/jf');
    expect(find.text('选择已添加的服务器'), findsOneWidget);
  });
}

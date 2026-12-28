import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/cinema_home_atmosphere.dart';
import 'package:jellyfin_universal_player/desktop_server_avatar.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/library_page.dart';
import 'package:jellyfin_universal_player/server_sessions.dart';
import 'package:jellyfin_universal_player/session_store.dart';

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
        'desktop leaves the injected client open on unmount '
        '${switchServer ? 'after switching servers' : 'without switching'}',
        (tester) async {
      const first = SavedSession(
        serverUrl: 'https://first.test/jf',
        userId: 'first-user',
        username: 'First account',
        token: 'first-token',
        serverName: 'First server',
      );
      const second = SavedSession(
        serverUrl: 'https://second.test/jf',
        userId: 'second-user',
        username: 'Second account',
        token: 'second-token',
        serverName: 'Second server',
      );
      FlutterSecureStorage.setMockInitialValues({});
      const store = SecureSessionStore();
      await store.saveServers(SavedServers([first, second], first.serverUrl));
      final client = _CloseTrackingClient((request) async {
        if (request.url.path.endsWith('/Images/Primary')) {
          return http.Response('', 404);
        }
        return http.Response('{"Items":[],"TotalRecordCount":0}', 200);
      });
      final api = JellyfinApi(client: client);
      addTearDown(api.dispose);
      await tester.binding.setSurfaceSize(const Size(1100, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        home: LibraryPage(
          api: api,
          sessionStore: store,
          openMediaDetails: (_, __) => const SizedBox.shrink(),
          openVideo: (_, __) => const SizedBox.shrink(),
          playMusic: (_, __, ___) {},
          stopMusic: () async {},
        ),
      ));
      await tester.pumpAndSettle();
      expect(api.token, first.token);
      expect(api.onSessionExpired, isNotNull);

      if (switchServer) {
        await tester.tap(find.byTooltip('切换 Jellyfin 服务器 · First server'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Second server'));
        await tester.pumpAndSettle();
        expect((await store.load())?.serverUrl, second.serverUrl);
        expect(api.token, isNull);
        expect(client.closeCalls, 0);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(api.onSessionExpired, isNull);
      expect(client.closeCalls, 0);
      if (switchServer) first.restoreOn(api);
      expect(await api.fetchLibraries(), isEmpty);
    });
  }

  testWidgets('desktop adds a server, isolates content and remembers selection',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'jf_server': 'https://first.test/jf',
      'jf_user_id': 'first-user',
      'jf_username': 'First account',
      'jf_token': 'first-token',
    });
    const store = SecureSessionStore();
    var loginRequests = 0;
    var musicStops = 0;
    final avatars = <String>[];
    Completer<void>? delayFirstDashboard;
    var firstAvailable = true;
    final client = MockClient((request) async {
      final host = request.url.host;
      final auth = request.headers['authorization'];
      if (request.url.path.endsWith('/AuthenticateByName')) {
        loginRequests++;
        expect(host, 'second.test');
        expect(auth, isNot(contains('Token=')));
        return http.Response(
            jsonEncode({
              'AccessToken': 'second-token',
              'User': {'Id': 'second-user'},
              'ServerName': 'Second server',
            }),
            200);
      }
      expect(auth, contains('Token="${host.split('.').first}-token"'));
      if (host == 'first.test' && !firstAvailable) {
        return http.Response('', 403);
      }
      if (request.url.path.endsWith('/Images/Primary')) {
        avatars.add(host);
        return host == 'first.test'
            ? http.Response.bytes(
                base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1Pe'
                    'AAAADElEQVR4nGMwaDkFAAJmAX/+3OX+AAAAAElFTkSuQmCC'),
                200,
                headers: {'content-type': 'image/png'},
              )
            : http.Response('', 404);
      }
      final isViews = request.url.path.endsWith('/UserViews');
      final isResume =
          host == 'first.test' && request.url.path.endsWith('/Items/Resume');
      if (isResume) await delayFirstDashboard?.future;
      return http.Response(
          jsonEncode({
            'Items': [
              if (isViews)
                {
                  'Id': 'same-id',
                  'Name': host == 'first.test' ? 'First films' : 'Second films',
                  'CollectionType': 'movies',
                },
              if (isResume)
                {
                  'Id': 'resume-movie',
                  'Name': 'Resume movie',
                  'Type': 'Movie',
                  'RunTimeTicks': 36000000000,
                  'UserData': {'PlaybackPositionTicks': 6000000000},
                },
            ],
            'TotalRecordCount': isViews || isResume ? 1 : 0,
          }),
          200);
    });
    await tester.binding.setSurfaceSize(const Size(1100, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> launch() async {
      await tester.pumpWidget(MaterialApp(
        home: LibraryPage(
          api: JellyfinApi(client: client),
          sessionStore: store,
          openMediaDetails: (_, __) => const SizedBox.shrink(),
          openVideo: (_, item) => Scaffold(body: Text('Video: ${item.id}')),
          playMusic: (_, __, ___) {},
          stopMusic: () async => musicStops++,
        ),
      ));
      await tester.pumpAndSettle();
    }

    await launch();
    final avatar = find.byType(DesktopServerAvatar);
    final avatarImage =
        find.descendant(of: avatar, matching: find.byType(Image));
    expect(tester.getSize(avatar), const Size(44, 44));
    expect(avatarImage, findsOneWidget);
    expect(find.text('first.test'), findsNothing);
    expect(avatars, ['first.test']);
    expect(find.text('First films'), findsWidgets);
    final directPlay = find.byTooltip('继续播放 Resume movie');
    await tester.ensureVisible(directPlay);
    await tester.tap(directPlay);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    final slide = find.byKey(const ValueKey('video-route-slide'));
    expect(tester.widget<FractionalTranslation>(slide).translation.dx,
        allOf(greaterThan(0), lessThan(1)));
    expect(find.text('Video: resume-movie'), findsOneWidget);
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('desktop-library-dock')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '资源库'), findsOneWidget);
    expect(find.text('First films'), findsNothing);
    expect(find.text('当前服务器'), findsOneWidget);
    await tester.tap(find.byTooltip('添加 Jellyfin 服务器'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final expand = find.byKey(const ValueKey('desktop-server-login-expand'));
    expect(tester.widget<ScaleTransition>(expand).scale.value,
        allOf(greaterThan(.78), lessThan(1)));
    await tester.pumpAndSettle();
    expect(tester.widget<ScaleTransition>(expand).scale.value, 1);
    final fields = find.byType(TextField);
    final form = find.descendant(
        of: find.byType(Dialog), matching: find.byType(CinemaGlassPane));
    expect(tester.getSize(form).width, 424);
    for (var i = 0; i < 3; i++) {
      expect(tester.getSize(fields.at(i)).height, greaterThanOrEqualTo(48));
    }
    expect(
        tester.getTopLeft(fields.at(1)).dy -
            tester.getBottomLeft(fields.at(0)).dy,
        14);
    await tester.enterText(fields.at(0), 'https://second.test/jellyfin/');
    await tester.enterText(fields.at(1), 'Second account');
    await tester.enterText(fields.at(2), 'not-saved-password');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    expect(find.text('Second server'), findsNothing);
    expect(find.text('Second films'), findsWidgets);
    expect(find.text('First films'), findsNothing);
    expect(avatarImage, findsNothing);
    expect(
        find.descendant(
            of: avatar, matching: find.byIcon(Icons.person_rounded)),
        findsOneWidget);
    expect(avatars, ['first.test', 'second.test']);
    expect(loginRequests, 1);
    expect(musicStops, 1);

    await tester.tap(find.byKey(const ValueKey('desktop-library-dock')));
    await tester.pumpAndSettle();
    final first =
        find.byKey(const ValueKey('server-card-https://first.test/jf'));
    final second =
        find.byKey(const ValueKey('server-card-https://second.test/jellyfin'));
    expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
    expect(tester.getTopLeft(first).dx, lessThan(tester.getTopLeft(second).dx));
    expect(tester.getSize(first), const Size(356, 144));
    firstAvailable = false;
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '资源库'), findsOneWidget);
    expect((await store.load())?.serverUrl, 'https://second.test/jellyfin');
    expect(musicStops, 1);

    await tester.tap(find.byKey(const ValueKey('library-home')));
    await tester.pumpAndSettle();
    final backdrop = find.byType(CinemaHomeAtmosphere);
    final originalBackdrop = tester.element(backdrop);
    firstAvailable = true;
    delayFirstDashboard = Completer<void>();
    await tester.tap(find.byTooltip('切换 Jellyfin 服务器 · Second server'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('first.test'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Second films'), findsWidgets);
    expect(find.text('First films'), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    final blocker = find.byKey(const ValueKey('desktop-server-switch-barrier'));
    expect(tester.widget<ModalBarrier>(blocker).color, isNull);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    delayFirstDashboard.complete();
    await tester.pump();
    await tester.pump();
    expect(tester.element(backdrop), same(originalBackdrop));
    expect(find.byTooltip('继续播放 Resume movie'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('First films'), findsWidgets);
    expect(find.text('Second films'), findsNothing);
    expect(avatarImage, findsOneWidget);
    expect(loginRequests, 1);
    expect(musicStops, 2);

    expect((await store.load())?.serverUrl, 'https://first.test/jf');
    final written = await store.storage.readAll();
    expect(written.containsKey('jf_token'), isFalse);
    expect(written.values.join(), isNot(contains('not-saved-password')));
    expect((await store.loadServers()).servers, hasLength(2));
    // Read the saved list in a separate store instance after selection.
    final restored = await const SecureSessionStore().load();
    expect(restored?.token, 'first-token');
  });
}

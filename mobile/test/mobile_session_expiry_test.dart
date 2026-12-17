import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

const _session = SavedSession(
  serverUrl: 'https://example.test/jf',
  token: 'test-token',
  userId: 'user-id',
  username: 'River',
);

class _Store implements SessionStore {
  SavedSession? saved = _session;
  int clears = 0;
  @override
  Future<SavedSession?> load() async => saved;
  @override
  Future<void> save(SavedSession value) async => saved = value;
  @override
  Future<void> clear() async {
    saved = null;
    clears++;
  }
}

/// If auth expires on any child screen, it is disposed rather than hidden.
class _PlaybackProbe extends StatefulWidget {
  const _PlaybackProbe(this.onDispose);
  final VoidCallback onDispose;
  @override
  State<_PlaybackProbe> createState() => _PlaybackProbeState();
}

class _PlaybackProbeState extends State<_PlaybackProbe> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('播放实例')));
}

http.Response _emptyItems() =>
    http.Response('{"Items": [], "TotalRecordCount": 0}', 200);

Future<void> _launch(
  WidgetTester tester,
  JellyfinApi api,
  SessionStore store,
) async {
  await tester.binding.setSurfaceSize(const Size(430, 920));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MobileApp(api: api, sessions: store));
  await tester.pump();
}

void main() {
  testWidgets('waits for the saved token check before entering the library', (
    tester,
  ) async {
    final store = _Store();
    final pending = Completer<http.Response>();
    var views = 0;
    final api = JellyfinApi(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/UserViews')) {
          views++;
          expect(req.headers['authorization'], contains('Token="test-token"'));
          return pending.future;
        }
        return _emptyItems();
      }),
    );
    await _launch(tester, api, store);
    expect(views, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byTooltip('更多操作'), findsNothing);
    pending.complete(_emptyItems());
    await tester.pumpAndSettle();
    expect(find.byTooltip('更多操作'), findsOneWidget);
    expect(views, 1);
  });

  for (final denied in [true, false]) {
    testWidgets(
      'saved login retries after ${denied ? '403' : 'offline'} without deleting token',
      (tester) async {
        final store = _Store();
        var available = false;
        final api = JellyfinApi(
          client: MockClient((req) async {
            if (available) return _emptyItems();
            if (denied) return http.Response('Forbidden', 403);
            throw http.ClientException('offline', req.url);
          }),
        );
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
        expect(find.byTooltip('更多操作'), findsOneWidget);
        expect(api.token, _session.token);
      },
    );
  }

  testWidgets('startup 401 removes token and asks for re-login', (
    tester,
  ) async {
    final store = _Store();
    final api = JellyfinApi(
      client: MockClient((_) async => http.Response('', 401)),
    );
    await _launch(tester, api, store);
    await tester.pumpAndSettle();
    expect(store.clears, 1);
    expect(api.token, isNull);
    expect(find.text('登录已失效，请重新登录。'), findsOneWidget);
    expect(find.text('重试自动登录'), findsNothing);
  });

  testWidgets(
    'runtime 403 preserves routes; 401 closes playback and removes token',
    (tester) async {
      final store = _Store();
      var disposed = 0;
      var status = 200;
      final api = JellyfinApi(
        client: MockClient(
          (_) async =>
              status == 200 ? _emptyItems() : http.Response('', status),
        ),
      );
      await _launch(tester, api, store);
      await tester.pumpAndSettle();
      final navigator = Navigator.of(
        tester.element(find.byType(Scaffold).first),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => _PlaybackProbe(() => disposed++)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('播放实例'), findsOneWidget);

      status = 403;
      await expectLater(api.fetchItems(), throwsA(isA<JellyfinApiException>()));
      await tester.pumpAndSettle();
      expect(find.text('播放实例'), findsOneWidget);
      expect(store.clears, 0);

      status = 401;
      await expectLater(api.fetchItems(), throwsA(isA<JellyfinApiException>()));
      await tester.pumpAndSettle();
      expect(find.text('播放实例'), findsNothing);
      expect(disposed, 1);
      expect(store.clears, 1);
      expect(api.token, isNull);
      expect(find.text('登录已失效，请重新登录。'), findsOneWidget);
    },
  );
}

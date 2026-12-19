import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_app.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

class _Session implements SessionStore {
  @override
  Future<SavedSession?> load() async => const SavedSession(
        serverUrl: 'https://example.test/jf',
        userId: 'viewer',
        username: 'viewer',
        token: 'test-token',
      );
  @override
  Future<void> save(SavedSession session) async {}
  @override
  Future<void> clear() async {}
}

http.Response page(String? id, String name, int total) => http.Response(
      jsonEncode({
        'Items': [
          if (id != null) {'Id': id, 'Name': name, 'Type': 'Movie'},
        ],
        'TotalRecordCount': total,
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> openSearch(
    WidgetTester tester, Size size, MockClient client) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MobileApp(
    api: JellyfinApi(client: client),
    sessions: _Session(),
    playbackBuilder: (_, item) => Scaffold(body: Text('Playing ${item.id}')),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('搜索'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('phone searches the server, pages and starts the chosen title',
      (tester) async {
    final offsets = <String?>[];
    final client = MockClient((request) async {
      final q = request.url.queryParameters;
      if (!q.containsKey('SearchTerm')) return page(null, '', 0);
      expect(request.url.path, '/jf/Users/viewer/Items');
      expect(q['SearchTerm'], '电影');
      expect(q['IncludeItemTypes'], 'Movie,Series,Episode,Video');
      offsets.add(q['StartIndex']);
      return q['StartIndex'] == '0' ? page('a', '结果一', 2) : page('b', '结果二', 2);
    });
    await openSearch(tester, const Size(390, 844), client);
    await tester.enterText(find.byType(TextField), '  电影  ');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(offsets, ['0', '1']);
    expect(find.text('结果一'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-item-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(find.text('Playing b'), findsOneWidget);
  });

  testWidgets('tablet keeps results beside details and ignores late queries',
      (tester) async {
    final late = Completer<http.Response>();
    final client = MockClient((request) async {
      final q = request.url.queryParameters['SearchTerm'];
      return switch (q) {
        'old' => await late.future,
        'new' => page('n', '新的结果', 1),
        _ => page(null, '', 0),
      };
    });
    await openSearch(tester, const Size(1024, 640), client);
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    late.complete(page('old', '过期结果', 1));
    await tester.pumpAndSettle();
    expect(find.text('过期结果'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('search-item-n')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-item-n')), findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('新的结果'), findsNothing);
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_bar.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_engine.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_playback.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_page.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_system.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

class _Engine implements MobileMusicEngine {
  final opened = <Uri>[];
  final seeks = <Duration>[];
  final _changes = StreamController<void>.broadcast();
  final _completion = StreamController<bool>.broadcast();
  @override
  Duration position = Duration.zero;
  @override
  bool playing = false;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<bool> get completed => _completion.stream;
  @override
  Stream<String> get errors => const Stream.empty();

  @override
  Future<void> prepare() async {}
  @override
  Future<void> open(Uri uri,
      {required Map<String, String> headers, Duration? start}) async {
    opened.add(uri);
    expect(headers['Authorization'], contains('Token="session"'));
    position = start ?? Duration.zero;
    playing = true;
    _changes.add(null);
  }

  @override
  Future<void> seek(Duration value) async {
    seeks.add(value);
    position = value;
    _changes.add(null);
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    _changes.add(null);
  }

  @override
  Future<void> setPlaying(bool value) async {
    playing = value;
    _changes.add(null);
  }

  @override
  Future<void> stop() async {
    playing = false;
  }

  @override
  Future<void> pauseForBackground() async {
    playing = false;
    _changes.add(null);
  }

  @override
  void allowForeground() {}

  @override
  Future<void> dispose() async {
    await _completion.close();
    await _changes.close();
  }
}

class _MusicSystem implements MobileMusicSystem {
  final incoming = StreamController<MobileMusicCommand>.broadcast();
  final snapshots = <MobileMusicSnapshot>[];
  int? owner;
  bool released = false;
  MobileMusicAccess access = MobileMusicAccess.background;
  @override
  Stream<MobileMusicCommand> get commands => incoming.stream;
  @override
  Future<MobileMusicAccess> acquire(int token) async {
    owner = token;
    return access;
  }

  @override
  Future<void> publish(int token, MobileMusicSnapshot snapshot) async {
    expect(token, owner);
    snapshots.add(snapshot);
  }

  @override
  Future<void> release(int token) async {
    expect(token, owner);
    released = true;
  }

  void send(MobileMusicAction action, {bool wrongOwner = false}) {
    incoming.add((owner: owner! + (wrongOwner ? 1 : 0), action: action));
  }
}

http.Response _json(Map<String, Object?> value) => http.Response(
      jsonEncode(value),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

const song1 = {'Id': 'one', 'Name': '首曲', 'Type': 'Audio', 'Album': '样本'};
const song2 = {'Id': 'two', 'Name': '末曲', 'Type': 'Audio', 'Album': '样本'};
const album = {'Id': 'record', 'Name': '样本专辑', 'Type': 'MusicAlbum'};

class _MusicFixture extends StatefulWidget {
  const _MusicFixture({required this.api, required this.engine, this.system});
  final JellyfinApi api;
  final _Engine engine;
  final _MusicSystem? system;

  @override
  State<_MusicFixture> createState() => _MusicFixtureState();
}

class _MusicFixtureState extends State<_MusicFixture> {
  final nav = GlobalKey<NavigatorState>();
  late final music = MobileMusicPlayback(
    api: widget.api,
    engine: widget.engine,
    system: widget.system,
  );

  @override
  void dispose() {
    music.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        navigatorKey: nav,
        builder: (_, navigator) => MobileMusicShell(
          navigator: navigator!,
          navigatorKey: nav,
          playback: music,
        ),
        home: Scaffold(
            body: Column(children: [
          for (final (label, library) in [
            ('收藏音乐', 'library'),
            ('其他音乐', 'other')
          ])
            TextButton(
              onPressed: () => nav.currentState!.push<void>(
                MaterialPageRoute(
                    builder: (_) => MobileMusicPage(
                          api: widget.api,
                          playback: music,
                          libraryId: library,
                          title: label,
                        )),
              ),
              child: Text(label),
            ),
        ])),
      );
}

void main() {
  testWidgets('background music retains its queue and honours system commands',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/Items') &&
          request.url.queryParameters['ParentId'] == 'record') {
        return _json({
          'Items': [song1, song2]
        });
      }
      if (path.endsWith('/Items')) {
        return _json({
          'Items': [album],
          'TotalRecordCount': 1
        });
      }
      if (path.endsWith('/Items/one')) return _json(song1);
      if (path.endsWith('/Items/two')) return _json(song2);
      if (path.endsWith('/PlaybackInfo')) {
        return _json({
          'MediaSources': [
            {'Id': 'source', 'SupportsDirectPlay': true}
          ]
        });
      }
      if (path.contains('/Sessions/Playing')) return _json({});
      fail('Unexpected request: $path');
    });
    final api = JellyfinApi(client: client)
      ..restoreSession(
          serverUrl: 'https://demo.test/jf',
          savedToken: 'session',
          savedUserId: 'u',
          savedUsername: 'listener');
    addTearDown(api.dispose);
    final engine = _Engine();
    final system = _MusicSystem();
    addTearDown(system.incoming.close);
    await tester
        .pumpWidget(_MusicFixture(api: api, engine: engine, system: system));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('样本专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('首曲'));
    await tester.pumpAndSettle();
    expect(system.snapshots.last.title, '首曲');
    expect(system.snapshots.last.playing, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(engine.playing, isTrue);
    expect(engine.opened, hasLength(1));

    system.send(MobileMusicAction.pause, wrongOwner: true);
    await tester.pump();
    expect(engine.playing, isTrue);
    system.send(MobileMusicAction.pause);
    await tester.pump();
    expect(engine.playing, isFalse);
    system.send(MobileMusicAction.play);
    await tester.pump();
    expect(engine.playing, isTrue);
    expect(engine.opened, hasLength(1));

    system.send(MobileMusicAction.next);
    await tester.pump();
    await tester.pump();
    expect(engine.opened.last.path, '/jf/Audio/two/stream');
    expect(system.snapshots.last.title, '末曲');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.opened, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(system.released, isTrue);
  });

  testWidgets('focus resumes same song only for temporary loss',
      (tester) async {
    final api = JellyfinApi(client: MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/Items/one')) return _json(song1);
      if (path.endsWith('/Items')) {
        return _json({
          'Items': [album],
          'TotalRecordCount': 1
        });
      }
      if (path.endsWith('/PlaybackInfo')) {
        return _json({
          'MediaSources': [
            {'Id': 'one', 'SupportsDirectPlay': true}
          ]
        });
      }
      if (path.contains('/Sessions/Playing')) return _json({});
      fail('Unexpected: $path');
    }))
      ..restoreSession(
          serverUrl: 'https://demo.test/jf',
          savedToken: 'session',
          savedUserId: 'u',
          savedUsername: 'listener');
    addTearDown(api.dispose);
    final engine = _Engine();
    final system = _MusicSystem();
    addTearDown(system.incoming.close);
    await tester
        .pumpWidget(_MusicFixture(api: api, engine: engine, system: system));
    final state = tester.state<_MusicFixtureState>(find.byType(_MusicFixture));
    final music = state.music;
    final item = JellyfinItem.fromJson(song1);
    await music.start(item, [item]);
    await tester.pump();

    system.send(MobileMusicAction.focusTransientLoss);
    await tester.pump();
    expect(engine.playing, isFalse);
    expect(system.snapshots.last.focusResumePending, isTrue);
    system.send(MobileMusicAction.focusGain, wrongOwner: true);
    await tester.pump();
    expect(engine.playing, isFalse);
    system.send(MobileMusicAction.focusGain);
    await tester.pump();
    expect(engine.playing, isTrue);
    expect(engine.opened, hasLength(1));

    system.send(MobileMusicAction.focusTransientLoss);
    await tester.pump();
    await music.toggle(); // explicit user pause cancels a temporary resume
    system.send(MobileMusicAction.focusGain);
    await tester.pump();
    expect(engine.playing, isFalse);

    await music.toggle();
    expect(engine.playing, isTrue);
    system.send(MobileMusicAction.focusLoss);
    await tester.pump();
    system.send(MobileMusicAction.focusGain);
    await tester.pump();
    expect(engine.playing, isFalse);

    await music.toggle();
    system.send(MobileMusicAction.focusTransientLoss);
    await tester.pump();
    await music.beginVideo();
    expect(find.byType(MobileMusicBar), findsOneWidget);
    music.endVideo();
    system.send(MobileMusicAction.focusGain); // old owner
    await tester.pump();
    expect(engine.playing, isFalse);
    expect(engine.opened, hasLength(1));

    await music.toggle();
    system.send(MobileMusicAction.focusTransientLoss);
    await tester.pump();
    await tester.tap(find.byTooltip('关闭音乐条'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭音乐条'), findsNothing);
    expect(system.released, isTrue);
    system.send(MobileMusicAction.focusGain);
    await tester.pump();
    expect(engine.playing, isFalse);
    expect(music.session.current, isNull);
  });

  testWidgets('scopes album browsing, plays a queue and seeks timed lyrics',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final paths = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      paths.add(path);
      final params = request.url.queryParameters;
      if (path.endsWith('/Items') && params['ParentId'] == 'library') {
        expect(params['Recursive'], 'true');
        expect(params['IncludeItemTypes'], 'MusicAlbum');
        return _json({
          'Items': [album],
          'TotalRecordCount': 1
        });
      }
      if (path.endsWith('/Items') && params['ParentId'] == 'other') {
        return _json({
          'Items': [album],
          'TotalRecordCount': 1
        });
      }
      if (path.endsWith('/Items') && params['ParentId'] == 'record') {
        expect(params['IncludeItemTypes'], 'Audio');
        return _json({
          'Items': [song1, song2]
        });
      }
      if (path.endsWith('/Items/one')) return _json(song1);
      if (path.endsWith('/Items/two')) return _json(song2);
      if (path.endsWith('/PlaybackInfo')) {
        return _json({
          'MediaSources': [
            {'Id': 'source', 'SupportsDirectPlay': true},
          ],
        });
      }
      if (path.endsWith('/Lyrics')) {
        return _json({
          'Lyrics': [
            {'Text': '开场歌词', 'Start': 0},
            {'Text': '唱到此处', 'Start': 10000000},
          ],
        });
      }
      if (path.contains('/Sessions/Playing')) return _json({});
      fail('Unexpected request: $path');
    });
    final api = JellyfinApi(client: client)
      ..restoreSession(
        serverUrl: 'https://demo.test/jf',
        savedToken: 'session',
        savedUserId: 'u',
        savedUsername: 'listener',
      );
    addTearDown(api.dispose);
    final engine = _Engine();
    await tester.pumpWidget(_MusicFixture(api: api, engine: engine));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('样本专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('首曲'));
    await tester.pumpAndSettle();
    expect(engine.opened.single.path, '/jf/Audio/one/stream');
    await tester.tap(find.text('正在播放 · 歌词和队列'));
    await tester.pumpAndSettle();
    expect(find.text('开场歌词'), findsOneWidget);
    await tester.ensureVisible(find.text('唱到此处'));
    await tester.tap(find.text('唱到此处'));
    await tester.pumpAndSettle();
    expect(engine.seeks, [const Duration(seconds: 1)]);
    await tester.tap(find.text('队列'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('末曲'));
    await tester.pumpAndSettle();
    expect(engine.opened.last.path, '/jf/Audio/two/stream');
    expect(paths,
        containsAll(['/jf/Audio/one/Lyrics', '/jf/Sessions/Playing/Stopped']));
    await tester.tap(find.byTooltip('关闭正在播放'));
    await tester.pumpAndSettle();
    final state = tester.state<_MusicFixtureState>(find.byType(_MusicFixture));
    state.nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('末曲'), findsOneWidget);
    expect(engine.playing, isTrue);
    await tester.tap(find.text('其他音乐'));
    await tester.pumpAndSettle();
    expect(find.text('末曲'), findsOneWidget);
    expect(find.byType(MobileMusicBar), findsOneWidget);
    expect(engine.opened, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

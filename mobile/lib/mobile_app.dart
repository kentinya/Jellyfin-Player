import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/quick_connect_dialog.dart';
import 'package:jellyfin_universal_player/session_store.dart';

import 'mobile_home.dart';
import 'mobile_playback_exit.dart';
import 'mobile_search.dart';
import 'mobile_video.dart';

const mobileSplitWidth = 720.0;

Uri mobileServer(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException(
        '请输入 HTTPS 服务器地址，例如 https://jellyfin.example.com');
  }
  return uri;
}

class MobileApp extends StatefulWidget {
  const MobileApp({
    super.key,
    this.api,
    this.sessions = const SecureSessionStore(),
    this.playbackBuilder,
  });
  final JellyfinApi? api;
  final SessionStore sessions;
  final Widget Function(JellyfinApi api, JellyfinItem item)? playbackBuilder;

  @override
  State<MobileApp> createState() => _MobileAppState();
}

class _MobileAppState extends State<MobileApp> {
  late final _api = widget.api ?? JellyfinApi(deviceLabel: 'Android');
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _ready = false, _restoring = true, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final saved = await widget.sessions.load();
      if (!mounted || saved == null) return;
      _server.text = saved.serverUrl;
      _user.text = saved.username;
      mobileServer(saved.serverUrl);
      _api.restoreSession(
        serverUrl: saved.serverUrl,
        savedToken: saved.token,
        savedUserId: saved.userId,
        savedUsername: saved.username,
      );
      _ready = true;
    } catch (_) {
      _error = '无法恢复上次的登录，请重新连接。';
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _signIn({BuildContext? quickConnectContext}) async {
    if (_busy) return;
    final username = _user.text.trim();
    if (quickConnectContext == null &&
        (username.isEmpty || _password.text.isEmpty)) {
      setState(() => _error = '请输入 Jellyfin 账号和密码。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _api.setServer(mobileServer(_server.text).toString());
      if (quickConnectContext == null) {
        await _api.login(username, _password.text);
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
        final credentials = await showDialog<QuickConnectCredentials>(
          context: quickConnectContext,
          builder: (_) => QuickConnectDialog(api: _api),
        );
        if (!mounted || credentials == null) return;
        _api.acceptQuickConnect(credentials);
      }
      if (!mounted) return;
      final saved = SavedSession(
        serverUrl: _api.baseUrl,
        token: _api.token!,
        userId: _api.userId!,
        username: _api.username ?? username,
      );
      // A storage failure should not discard a valid in-memory session.
      try {
        await widget.sessions.save(saved);
      } catch (_) {
        if (mounted) {
          _error = '已连接，但这台设备无法保存登录，下次需重新连接。';
        }
      }
      if (!mounted) return;
      _user.text = saved.username;
      _password.clear();
      _ready = true;
    } on FormatException catch (e) {
      _error = e.message;
    } on JellyfinApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '连接失败，请检查 Jellyfin 服务和网络。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.sessions.clear();
    } catch (_) {
      if (mounted) setState(() => _error = '未能清除本地会话，请重试退出。');
      return;
    }
    if (!mounted) return;
    _api.logout();
    setState(() {
      _ready = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _api.dispose();
    _server.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Jellyfin Cinema',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: cinemaAccent, brightness: Brightness.dark),
          scaffoldBackgroundColor: cinemaBase,
          appBarTheme: const AppBarTheme(
            backgroundColor: cinemaBase,
            surfaceTintColor: Colors.transparent,
          ),
          navigationBarTheme: const NavigationBarThemeData(
            backgroundColor: Color(0xFF111823),
            indicatorColor: Color(0xFF293B55),
          ),
          navigationRailTheme: const NavigationRailThemeData(
            backgroundColor: cinemaBase,
            indicatorColor: Color(0xFF293B55),
          ),
          useMaterial3: true,
        ),
        home: _restoring
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : _ready
                ? _Library(
                    api: _api,
                    signOut: _signOut,
                    notice: _error,
                    playbackBuilder: widget.playbackBuilder)
                : _login(),
      );

  Widget _login() => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.play_circle_outline_rounded,
                        size: 52, color: Color(0xFFA8CDFF)),
                    const SizedBox(height: 14),
                    const Text('Jellyfin Cinema',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 29, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    const Text('连接你的 Jellyfin 服务器',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _server,
                      enabled: !_busy,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: const InputDecoration(
                          labelText: '服务器地址（HTTPS）',
                          border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _user,
                      enabled: !_busy,
                      autocorrect: false,
                      decoration: const InputDecoration(
                          labelText: '账号', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      enabled: !_busy,
                      obscureText: true,
                      decoration: const InputDecoration(
                          labelText: '密码', border: OutlineInputBorder()),
                      onSubmitted: (_) => unawaited(_signIn()),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: 12),
                      Text(error,
                          style: const TextStyle(color: Colors.orangeAccent)),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy ? null : _signIn,
                      child: Text(_busy ? '正在连接…' : '登录'),
                    ),
                    const SizedBox(height: 8),
                    Builder(
                      builder: (loginContext) => OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _signIn(quickConnectContext: loginContext),
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('快速连接'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

enum _Shelf {
  resume('首页', Icons.home_rounded),
  movies('电影', Icons.movie_outlined),
  series('电视剧', Icons.live_tv_rounded);

  const _Shelf(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _Library extends StatefulWidget {
  const _Library(
      {required this.api,
      required this.signOut,
      this.notice,
      this.playbackBuilder});
  final JellyfinApi api;
  final VoidCallback signOut;
  final String? notice;
  final Widget Function(JellyfinApi api, JellyfinItem item)? playbackBuilder;

  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  _Shelf _shelf = _Shelf.resume;
  JellyfinItem? _selected;
  late Future<List<JellyfinItem>> _items = _load();
  late Future<List<JellyfinItem>> _homeMovies = _loadHomeMovies();

  Future<List<JellyfinItem>> _loadHomeMovies() async {
    try {
      return await widget.api.fetchItems(types: 'Movie', limit: 12);
    } catch (_) {
      // Home can still show queued items if its secondary shelf is unavailable.
      return const [];
    }
  }

  Future<List<JellyfinItem>> _load() => switch (_shelf) {
        _Shelf.resume => widget.api.fetchResume(),
        _Shelf.movies => widget.api.fetchItems(types: 'Movie', limit: 60),
        _Shelf.series => widget.api.fetchItems(types: 'Series', limit: 60),
      };

  void _reload() => setState(() {
        _items = _load();
        if (_shelf == _Shelf.resume) _homeMovies = _loadHomeMovies();
      });

  void _change(int index) => setState(() {
        _shelf = _Shelf.values[index];
        _selected = null;
        _items = _load();
      });

  void _open(JellyfinItem item, {required bool split}) {
    if (split) {
      setState(() => _selected = item);
    } else {
      unawaited(Navigator.of(context).push<void>(
        MaterialPageRoute(
            builder: (context) => Scaffold(
                  appBar: AppBar(title: Text(item.seriesName ?? item.name)),
                  body: _Details(api: widget.api, item: item, play: _play),
                )),
      ));
    }
  }

  void _openSearch() {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => MobileSearchPage(
        api: widget.api,
        splitWidth: mobileSplitWidth,
        details: (item) => _Details(api: widget.api, item: item, play: _play),
      ),
    )));
  }

  Future<void> _play(JellyfinItem item) async {
    final exit = await Navigator.of(context).push<MobilePlaybackExitResult>(
      MaterialPageRoute(
        builder: (context) =>
            widget.playbackBuilder?.call(widget.api, item) ??
            MobileVideoPage(api: widget.api, item: item),
      ),
    );
    if (exit != null) await exit.synchronized;
    if (mounted && _shelf == _Shelf.resume) _reload();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
        final split = size.maxWidth >= mobileSplitWidth;
        final content = _shelfBody(split);
        final showDetails =
            split && (_shelf != _Shelf.resume || _selected != null);
        return Scaffold(
          appBar: AppBar(
            title: _shelf == _Shelf.resume
                ? const Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.play_circle_fill_rounded,
                        color: cinemaAccent, size: 25),
                    SizedBox(width: 9),
                    Flexible(
                        child: Text('Jellyfin Cinema',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 19, fontWeight: FontWeight.w700))),
                  ])
                : Text(_shelf.label,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
            actions: [
              IconButton(
                  tooltip: '搜索',
                  icon: const Icon(Icons.search_rounded),
                  onPressed: _openSearch),
              IconButton(
                  tooltip: '刷新',
                  icon: const Icon(Icons.refresh),
                  onPressed: _reload),
              IconButton(
                  tooltip: '退出登录',
                  icon: const Icon(Icons.logout),
                  onPressed: () async {
                    final should = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('退出 Jellyfin？'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('取消')),
                          FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('退出')),
                        ],
                      ),
                    );
                    if (mounted && should == true) widget.signOut();
                  }),
            ],
          ),
          bottomNavigationBar: split
              ? null
              : NavigationBar(
                  height: 65,
                  selectedIndex: _shelf.index,
                  onDestinationSelected: _change,
                  destinations: [
                    for (final shelf in _Shelf.values)
                      NavigationDestination(
                          icon: Icon(shelf.icon), label: shelf.label),
                  ],
                ),
          body: SafeArea(
              top: false,
              child: split
                  ? Row(children: [
                      NavigationRail(
                        selectedIndex: _shelf.index,
                        onDestinationSelected: _change,
                        labelType: NavigationRailLabelType.all,
                        destinations: [
                          for (final shelf in _Shelf.values)
                            NavigationRailDestination(
                                icon: Icon(shelf.icon),
                                label: Text(shelf.label)),
                        ],
                      ),
                      const VerticalDivider(width: 1, color: cinemaGlass),
                      Expanded(flex: 3, child: content),
                      if (showDetails)
                        const VerticalDivider(width: 1, color: cinemaGlass),
                      if (showDetails)
                        Expanded(
                            flex: 2,
                            child: _selected == null
                                ? const Center(child: Text('点选海报查看详情'))
                                : _Details(
                                    key: ValueKey(_selected!.id),
                                    api: widget.api,
                                    item: _selected!,
                                    play: _play)),
                    ])
                  : content),
        );
      });

  Widget _shelfBody(bool split) => FutureBuilder<List<JellyfinItem>>(
        key: ValueKey(_shelf),
        future: _items,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) return _problem(snapshot.error, _reload);
          final items = snapshot.data ?? const <JellyfinItem>[];
          if (_shelf == _Shelf.resume) {
            return FutureBuilder<List<JellyfinItem>>(
              future: _homeMovies,
              builder: (context, movies) {
                if (items.isEmpty &&
                    movies.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                return CinemaHome(
                  api: widget.api,
                  resume: items,
                  movies: movies.data ?? const [],
                  wide: split && _selected == null,
                  play: _play,
                  details: (item) => _open(item, split: split),
                  openMovies: () => _change(_Shelf.movies.index),
                  notice: widget.notice,
                );
              },
            );
          }
          if (items.isEmpty) {
            return Center(child: Text('这个媒体库暂时没有内容。'));
          }
          return CustomScrollView(slivers: [
            if (widget.notice case final notice?)
              SliverToBoxAdapter(
                  child: Padding(
                      padding: const EdgeInsets.all(12), child: Text(notice))),
            SliverPadding(
              padding: const EdgeInsets.all(14),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 185,
                  childAspectRatio: .63,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return InkWell(
                    key: ValueKey('mobile-item-${item.id}'),
                    onTap: () => _open(item, split: split),
                    borderRadius: BorderRadius.circular(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                            child: SizedBox(
                                width: double.infinity,
                                child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: CinemaArtwork(
                                        api: widget.api,
                                        item: item,
                                        wide: false)))),
                        const SizedBox(height: 6),
                        Text(item.seriesName ?? item.name,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(item.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall),
                      ],
                    ),
                  );
                },
              ),
            ),
          ]);
        },
      );
}

class _Details extends StatefulWidget {
  const _Details(
      {super.key, required this.api, required this.item, required this.play});
  final JellyfinApi api;
  final JellyfinItem item;
  final ValueChanged<JellyfinItem> play;

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  late Future<List<JellyfinItem>> _episodes =
      widget.api.fetchSeriesEpisodes(widget.item.id);

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
          child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: CinemaArtwork(api: widget.api, item: item, wide: true),
            ),
          ),
          const SizedBox(height: 16),
          Text(item.seriesName ?? item.name,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(item.subtitle),
          if (item.overview case final overview? when overview.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(overview, maxLines: 6, overflow: TextOverflow.ellipsis),
          ],
          if (item.playable) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => widget.play(item),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(item.hasResume ? '继续播放' : '播放'),
            ),
          ],
        ]),
      )),
      if (item.type == 'Series')
        FutureBuilder<List<JellyfinItem>>(
          future: _episodes,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SliverToBoxAdapter(child: LinearProgressIndicator());
            }
            if (snapshot.hasError) {
              return SliverToBoxAdapter(
                  child: _problem(
                      snapshot.error,
                      () => setState(() => _episodes =
                          widget.api.fetchSeriesEpisodes(item.id))));
            }
            final episodes = snapshot.data ?? const <JellyfinItem>[];
            if (episodes.isEmpty) {
              return const SliverToBoxAdapter(
                  child: Center(child: Text('没有可见的剧集。')));
            }
            return SliverList.builder(
              itemCount: episodes.length,
              itemBuilder: (context, index) {
                final episode = episodes[index];
                return ListTile(
                  leading: const Icon(Icons.play_arrow_rounded),
                  title: Text(episode.name),
                  subtitle: Text(episode.subtitle),
                  onTap: () => widget.play(episode),
                );
              },
            );
          },
        ),
    ]);
  }
}

Widget _problem(Object? error, VoidCallback retry) => Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(error is JellyfinApiException ? error.message : '暂时无法读取媒体库'),
          TextButton(onPressed: retry, child: const Text('重试')),
        ]),
      ),
    );

import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';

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

  Future<void> _signIn() async {
    if (_busy) return;
    final username = _user.text.trim();
    if (username.isEmpty || _password.text.isEmpty) {
      setState(() => _error = '请输入 Jellyfin 账号和密码。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _api.setServer(mobileServer(_server.text).toString());
      await _api.login(username, _password.text);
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
              seedColor: const Color(0xFFA8CDFF), brightness: Brightness.dark),
          scaffoldBackgroundColor: const Color(0xFF11151C),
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
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

enum _Shelf {
  resume('继续观看', Icons.play_circle_outline_rounded),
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

  Future<List<JellyfinItem>> _load() => switch (_shelf) {
        _Shelf.resume => widget.api.fetchResume(),
        _Shelf.movies => widget.api.fetchItems(types: 'Movie', limit: 60),
        _Shelf.series => widget.api.fetchItems(types: 'Series', limit: 60),
      };

  void _reload() => setState(() => _items = _load());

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

  Future<void> _play(JellyfinItem item) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (context) =>
          widget.playbackBuilder?.call(widget.api, item) ??
          MobileVideoPage(api: widget.api, item: item),
    ));
    if (mounted && _shelf == _Shelf.resume) _reload();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
        final split = size.maxWidth >= mobileSplitWidth;
        final content = _shelfBody(split);
        return Scaffold(
          appBar: AppBar(
            title: Text(_shelf.label),
            actions: [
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
                      const VerticalDivider(width: 1),
                      Expanded(flex: 3, child: content),
                      const VerticalDivider(width: 1),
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
          if (items.isEmpty) {
            return Center(
                child: Text(_shelf == _Shelf.resume
                    ? '没有待续播的影片，去电影或电视剧看看。'
                    : '这个媒体库暂时没有内容。'));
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
                        Expanded(child: _Poster(api: widget.api, item: item)),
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
          Text(item.seriesName ?? item.name,
              style: Theme.of(context).textTheme.headlineSmall),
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

class _Poster extends StatelessWidget {
  const _Poster({required this.api, required this.item});
  final JellyfinApi api;
  final JellyfinItem item;

  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: Color(0xFF263142),
      child: Center(child: Icon(Icons.movie_outlined, size: 32)),
    );
    return SizedBox(
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          api.imageUrl(item.seriesId ?? item.id, width: 360).toString(),
          headers: api.mediaHeaders,
          excludeFromSemantics: true,
          fit: BoxFit.cover,
          frameBuilder: (_, image, frame, immediate) =>
              immediate || frame != null ? image : placeholder,
          errorBuilder: (_, __, ___) => placeholder,
        ),
      ),
    );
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

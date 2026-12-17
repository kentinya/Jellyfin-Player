import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/quick_connect_dialog.dart';
import 'package:jellyfin_universal_player/session_store.dart';

import 'mobile_advanced_audio.dart';
import 'mobile_catalog.dart';
import 'mobile_home.dart';
import 'mobile_lan_http.dart';

export 'mobile_lan_http.dart' show mobileServer;
import 'mobile_episode_autoplay.dart';
import 'mobile_hdr_surface_page.dart';
import 'mobile_music_page.dart';
import 'mobile_playback_exit.dart';
import 'mobile_playback_preferences.dart';
import 'mobile_source_policy.dart';
import 'mobile_search.dart';
import 'mobile_video.dart';

const mobileSplitWidth = 720.0;
// Isolated A/B entry for explicitly enabled engineering builds only.
const _hdrLab = bool.fromEnvironment('ENABLE_HDR_LAB');

enum _HdrTrialPath { flutterTexture, nativeSurface }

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
  final _lan = MobileLanHttp();
  late final _api =
      widget.api ?? JellyfinApi(client: _lan, deviceLabel: 'Android');
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _ready = false, _restoring = true, _busy = false, _allowLan = false;
  bool get _isLanInput =>
      _server.text.trim().toLowerCase().startsWith('http://');
  String? _error;

  @override
  void initState() {
    super.initState();
    mobileLanSessions[_api] = _lan;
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
      final target = mobileServer(_server.text, allowLanHttp: _allowLan);
      if (target.scheme == 'http') {
        if (widget.api != null) {
          throw const FormatException('此连接未使用安全局域网传输。');
        }
        await _lan.authorize(target);
        // Never restore a previous HTTPS token after changing to cleartext.
        _api.logout();
        await widget.sessions.clear();
      } else {
        _lan.revoke();
      }
      if (!mounted) return;
      _api.setServer(target.toString());
      if (quickConnectContext == null) {
        await _api.login(username, _password.text);
      } else {
        if (!quickConnectContext.mounted) return;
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
        if (target.scheme == 'https') await widget.sessions.save(saved);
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
      if (!_ready) _lan.revoke();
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
    _lan.revoke();
    setState(() {
      _ready = false;
      _allowLan = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _api.dispose();
    _lan.close();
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
                      onChanged: (_) => setState(() => _allowLan = false),
                      decoration: const InputDecoration(
                          labelText: '服务器地址（优先 HTTPS）',
                          border: OutlineInputBorder()),
                    ),
                    if (_isLanInput)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _allowLan,
                        onChanged: _busy
                            ? null
                            : (checked) =>
                                setState(() => _allowLan = checked == true),
                        title: const Text('仅本次信任这个局域网 HTTP 地址'),
                        subtitle: const Text(
                          'HTTP 不加密，账号和播放数据可能被同网设备读取。请只在自己的 Wi-Fi 或有线网络使用。退出后需重新确认。',
                        ),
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
  JellyfinLibrary? _library;
  JellyfinItem? _selected;
  List<JellyfinLibrary> _libraries = const [];
  bool _viewsBusy = true;
  String? _viewsError;
  int _viewsGeneration = 0;
  int _catalogRevision = 0;
  late final Future<MobileSourceMode> _savedMode =
      MobilePlaybackPreferences.load();
  MobileSourceMode? _sourceMode;

  late final Future<bool> _savedHighCache =
      MobilePlaybackPreferences.loadHighBitrateCache();
  bool? _highCache;

  late final Future<MobileAudioOutput> _savedAudioOutput =
      MobilePlaybackPreferences.loadAudioOutput();
  MobileAudioOutput? _audioOutput;

  Future<void> _showAdvancedAudio() async {
    final current = _audioOutput ?? await _savedAudioOutput;
    if (!mounted) return;
    final chosen =
        await MobilePlaybackPreferences.chooseAudio(context, current);
    if (!mounted || chosen == null || chosen == current) return;
    _audioOutput = chosen;
    final stored = await MobilePlaybackPreferences.saveAudioOutput(chosen);
    if (mounted && !stored) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('音频选择仅在当前会话生效。')),
      );
    }
  }

  Future<void> _showVideoCachePreferences() async {
    final current = _highCache ?? await _savedHighCache;
    if (!mounted) return;
    final chosen =
        await MobilePlaybackPreferences.chooseCache(context, current);
    if (!mounted || chosen == null || chosen == current) return;
    _highCache = chosen;
    final saved = await MobilePlaybackPreferences.saveHighBitrateCache(chosen);
    if (mounted && !saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('缓存选项只在当前会话生效，未能保存到设备。')),
      );
    }
  }

  Future<void> _showPlaybackPreferences() async {
    final current = _sourceMode ?? await _savedMode;
    if (!mounted) return;
    final chosen = await MobilePlaybackPreferences.choose(context, current);
    if (!mounted || chosen == null || chosen == current) return;
    _sourceMode = chosen;
    final saved = await MobilePlaybackPreferences.save(chosen);
    if (mounted && !saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前会话已采用新策略，未能保存到设备。')),
      );
    }
  }

  Future<List<JellyfinItem>>? _resume;
  Future<List<JellyfinItem>>? _homeMovies;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLibraries());
  }

  Future<void> _loadLibraries() async {
    final generation = ++_viewsGeneration;
    setState(() {
      _viewsBusy = true;
      _viewsError = null;
    });
    try {
      final views = await widget.api.fetchLibraries();
      if (!mounted || generation != _viewsGeneration) return;
      setState(() {
        _libraries = views;
        final id = _library?.id;
        if (id != null) {
          _library = views.where((view) => view.id == id).firstOrNull;
          if (_library == null) _selected = null;
        }
      });
    } catch (_) {
      if (mounted && generation == _viewsGeneration) {
        setState(() => _viewsError = '暂时无法读取媒体库。');
      }
    } finally {
      if (mounted && generation == _viewsGeneration) {
        setState(() => _viewsBusy = false);
      }
    }
  }

  Future<List<JellyfinItem>> _loadHomeMovies() async {
    try {
      return await widget.api.fetchItems(types: 'Movie', limit: 12);
    } catch (_) {
      // Home can still show queued items if its secondary shelf is unavailable.
      return const [];
    }
  }

  void _reload() {
    setState(() {
      _resume = null;
      _homeMovies = null;
      _catalogRevision++;
    });
    unawaited(_loadLibraries());
  }

  void _change(JellyfinLibrary? library) {
    if (library?.isMusic == true) {
      unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => MobileMusicPage(
            api: widget.api, libraryId: library!.id, title: library.name),
      )));
      return;
    }
    setState(() {
      _library = library;
      _selected = null;
    });
  }

  List<JellyfinLibrary> get _movieLibraries =>
      _libraries.where((view) => view.isMovies).toList();

  void _openMovies() {
    final libraries = _movieLibraries;
    if (libraries.length == 1) {
      _change(libraries.single);
    } else {
      unawaited(_chooseLibrary(moviesOnly: libraries.isNotEmpty));
    }
  }

  Future<void> _chooseLibrary({bool moviesOnly = false}) async {
    final libraries = moviesOnly ? _movieLibraries : _libraries;
    final result = await showModalBottomSheet<JellyfinLibrary>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            ListTile(title: Text(moviesOnly ? '选择电影库' : '媒体库')),
            if (_viewsBusy && _libraries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_viewsError != null && _libraries.isEmpty)
              ListTile(
                title: Text(_viewsError!),
                trailing: const Icon(Icons.refresh),
                onTap: () {
                  Navigator.pop(sheet);
                  unawaited(_loadLibraries());
                },
              )
            else if (_libraries.isEmpty)
              const ListTile(title: Text('当前账号没有可浏览的媒体库。')),
            for (final view in libraries)
              ListTile(
                key: ValueKey('mobile-library-more-${view.id}'),
                leading: Icon(mobileLibraryIcon(view)),
                title: Text(view.name),
                selected: view.id == _library?.id,
                onTap: () => Navigator.pop(sheet, view),
              ),
          ],
        ),
      ),
    );
    if (mounted && result != null) _change(result);
  }

  void _open(JellyfinItem item, {required bool split}) {
    if (split) {
      setState(() => _selected = item);
    } else {
      unawaited(Navigator.of(context).push<void>(
        MaterialPageRoute(
            builder: (context) => Scaffold(
                  appBar: AppBar(title: Text(item.seriesName ?? item.name)),
                  body: _Details(
                      api: widget.api,
                      item: item,
                      play: _play,
                      trial: _hdrLab ? _offerHdr10Trial : null),
                )),
      ));
    }
  }

  void _openSearch() {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => MobileSearchPage(
        api: widget.api,
        splitWidth: mobileSplitWidth,
        library: _library,
        details: (item) => _Details(
            api: widget.api,
            item: item,
            play: _play,
            trial: _hdrLab ? _offerHdr10Trial : null),
      ),
    )));
  }

  Future<void> _offerHdr10Trial(JellyfinItem item) async {
    final choice = await showDialog<_HdrTrialPath>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('HDR10 原片试播'),
        content: const Text(
          '这次试播不写观看进度。用同一段视频分别试原有纹理和原生显示路径；两者都不代表屏幕 HDR 输出已验证。'
          '原生显示仅保留基础控件，不验证字幕与画质选项。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, _HdrTrialPath.nativeSurface),
            child: const Text('原生显示试播'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialog, _HdrTrialPath.flutterTexture),
            child: const Text('开始试播'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == _HdrTrialPath.nativeSurface) {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => MobileHdrSurfacePage(api: widget.api, item: item),
      ));
    } else {
      await _play(item, hdr10Trial: true);
    }
  }

  Future<void> _play(JellyfinItem item, {bool hdr10Trial = false}) async {
    final custom = widget.playbackBuilder;
    final mode = custom == null
        ? (_sourceMode ?? await _savedMode)
        : MobileSourceMode.originalOnly;
    final highCache = custom == null && (_highCache ?? await _savedHighCache);
    final audioOutput = custom == null && !hdr10Trial
        ? (_audioOutput ?? await _savedAudioOutput)
        : MobileAudioOutput.pcm;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    var target = item;
    var episodeTracks = const MobileEpisodeTracks();
    var continueFullscreen = false;
    while (mounted && navigator.mounted) {
      final playing = target;
      final inheritedTracks = episodeTracks;
      final resumeFullscreen = continueFullscreen;
      final exit = await navigator.push<MobilePlaybackExitResult>(
        MaterialPageRoute(
          builder: (context) =>
              custom?.call(widget.api, playing) ??
              MobileVideoPage(
                api: widget.api,
                item: playing,
                sourceMode: mode,
                highBitrateCache: highCache,
                audioOutput: audioOutput,
                hdr10Trial: hdr10Trial,
                episodeTracks: inheritedTracks,
                startFullscreen: resumeFullscreen,
              ),
        ),
      );
      final next = exit?.next;
      if (!hdr10Trial && next != null && next.id != playing.id) {
        episodeTracks = exit?.episodeTracks ?? const MobileEpisodeTracks();
        continueFullscreen = exit?.continueFullscreen == true;
        target = next;
        continue;
      }
      if (exit != null) await exit.synchronized;
      if (mounted) setState(() => _resume = null);
      return;
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
        final split = size.maxWidth >= mobileSplitWidth;
        final content = _shelfBody(split);
        final showDetails = split && (_library != null || _selected != null);
        final limit = split ? 8 : 2;
        final direct = _libraries.take(limit).toList();
        final hasMore = _libraries.length > direct.length || direct.isEmpty;
        final selected = direct.indexWhere((view) => view.id == _library?.id);
        final navIndex = _library == null
            ? 0
            : selected >= 0
                ? selected + 1
                : direct.length + 1;
        void selectDestination(int index) {
          if (index == 0) {
            _change(null);
          } else if (index <= direct.length) {
            _change(direct[index - 1]);
          } else {
            unawaited(_chooseLibrary());
          }
        }

        return Scaffold(
          appBar: AppBar(
            title: _library == null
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
                : Text(_library!.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
              PopupMenuButton<String>(
                tooltip: '更多操作',
                onSelected: (choice) async {
                  if (choice == 'video-cache') {
                    await _showVideoCachePreferences();
                    return;
                  }
                  if (choice == 'advanced-audio') {
                    await _showAdvancedAudio();
                    return;
                  }
                  if (choice == 'strategy') {
                    await _showPlaybackPreferences();
                    return;
                  }
                  final should = await showDialog<bool>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      title: const Text('退出 Jellyfin？'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dialog, false),
                            child: const Text('取消')),
                        FilledButton(
                            onPressed: () => Navigator.pop(dialog, true),
                            child: const Text('退出')),
                      ],
                    ),
                  );
                  if (mounted && should == true) widget.signOut();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'strategy', child: Text('播放策略')),
                  PopupMenuItem(value: 'video-cache', child: Text('视频缓存')),
                  PopupMenuItem(value: 'advanced-audio', child: Text('高级音频')),
                  PopupMenuItem(value: 'sign-out', child: Text('退出登录')),
                ],
              ),
            ],
          ),
          bottomNavigationBar: split
              ? null
              : NavigationBar(
                  height: 65,
                  selectedIndex: navIndex,
                  onDestinationSelected: selectDestination,
                  destinations: [
                    const NavigationDestination(
                        icon: Icon(Icons.home_rounded), label: '首页'),
                    for (final view in direct)
                      NavigationDestination(
                        key: ValueKey('mobile-library-${view.id}'),
                        icon: Icon(mobileLibraryIcon(view)),
                        tooltip: view.name,
                        label: view.name,
                      ),
                    if (hasMore)
                      const NavigationDestination(
                        key: ValueKey('mobile-library-more'),
                        icon: Icon(Icons.video_library_outlined),
                        label: '媒体库',
                      ),
                  ],
                ),
          body: SafeArea(
              top: false,
              child: split
                  ? Row(children: [
                      NavigationRail(
                        selectedIndex: navIndex,
                        scrollable: true,
                        onDestinationSelected: selectDestination,
                        labelType: NavigationRailLabelType.all,
                        destinations: [
                          const NavigationRailDestination(
                              icon: Icon(Icons.home_rounded),
                              label: Text('首页')),
                          for (final view in direct)
                            NavigationRailDestination(
                              icon: Icon(mobileLibraryIcon(view)),
                              label: Tooltip(
                                message: view.name,
                                child: SizedBox(
                                  width: 66,
                                  child: Text(view.name,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ),
                              ),
                            ),
                          if (hasMore)
                            const NavigationRailDestination(
                              icon: Icon(Icons.video_library_outlined),
                              label: Text('媒体库'),
                            ),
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
                                    play: _play,
                                    trial: _hdrLab ? _offerHdr10Trial : null)),
                    ])
                  : content),
        );
      });

  Widget _shelfBody(bool split) {
    final library = _library;
    if (library != null) {
      return MobileCatalog(
        key: ValueKey((library.id, _catalogRevision)),
        api: widget.api,
        library: library,
        onOpen: (item) => _open(item, split: split),
      );
    }
    return FutureBuilder<List<JellyfinItem>>(
      future: _resume ??= widget.api.fetchResume(),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return _problem(snapshot.error, _reload);
        final items = snapshot.data ?? const <JellyfinItem>[];
        return FutureBuilder<List<JellyfinItem>>(
          future: _homeMovies ??= _loadHomeMovies(),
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
              openMovies: _openMovies,
              movieShelfActionLabel: switch (_movieLibraries.length) {
                0 => '浏览媒体库',
                1 => '查看全部',
                _ => '选择电影库',
              },
              notice: widget.notice ?? _viewsError,
            );
          },
        );
      },
    );
  }
}

class _Details extends StatefulWidget {
  const _Details(
      {super.key,
      required this.api,
      required this.item,
      required this.play,
      required this.trial});
  final JellyfinApi api;
  final JellyfinItem item;
  final ValueChanged<JellyfinItem> play;
  final ValueChanged<JellyfinItem>? trial;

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
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.icon(
                  onPressed: () => widget.play(item),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(item.hasResume ? '继续播放' : '播放'),
                ),
                if (widget.trial case final trial?)
                  OutlinedButton(
                    onPressed: () => trial(item),
                    child: const Text('HDR10 试播'),
                  ),
              ],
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
                  trailing: widget.trial == null
                      ? null
                      : PopupMenuButton<String>(
                          tooltip: '剧集播放选项',
                          onSelected: (_) => widget.trial?.call(episode),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'hdr10', child: Text('HDR10 试播')),
                          ],
                        ),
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

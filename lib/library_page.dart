import 'dart:async';
import 'dart:io' show Platform;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_appearance.dart';
import 'cinema_browse.dart';
import 'cinema_glass.dart';
import 'cinema_home_atmosphere.dart';
import 'cinema_palette.dart';
import 'desktop_page_route.dart';
import 'desktop_search_page.dart';
import 'desktop_server_avatar.dart';
import 'desktop_settings_page.dart';
import 'jellyfin_api.dart';
import 'music_library_view.dart';
import 'quick_connect_dialog.dart';
import 'screen_library_data.dart';
import 'screen_library_view.dart';
import 'server_library_page.dart';
import 'server_sessions.dart';
import 'session_store.dart';
import 'video_playback_route.dart';

typedef LibraryRoute = Widget Function(JellyfinApi api, JellyfinItem item);
typedef LibraryMusicAction = void Function(
  JellyfinApi api,
  JellyfinItem track,
  List<JellyfinItem> queue,
);

/// Owns sign-in, dashboard, media browsing and search. Playback entry points
/// are wired by the app, so browsing does not depend on a playback engine.
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.openMediaDetails,
    required this.openVideo,
    required this.playMusic,
    required this.stopMusic,
    this.openHomeDetails,
    this.api,
    this.sessionStore = const SecureSessionStore(),
  });

  final LibraryRoute openMediaDetails, openVideo;
  final LibraryRoute? openHomeDetails;
  final LibraryMusicAction playMusic;
  final Future<void> Function() stopMusic;

  /// Optional caller-owned API for this widget's lifetime. Keep its HTTP
  /// client open while mounted, including after switching servers.
  final JellyfinApi? api;
  final SessionStore sessionStore;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage>
    with SingleTickerProviderStateMixin {
  late final _injectedApi = widget.api;
  // Sessions created during a server switch share this API's HTTP client.
  late final _initialApi = _injectedApi ?? JellyfinApi();
  late JellyfinApi api = _initialApi;
  late final _servers = ServerSessions(widget.sessionStore);
  var _homeCache = ScreenLibraryHomeCache();
  final _homeScroll = DesktopHomeScrollController();
  final _shellFocus = FocusNode();
  final _searchFocus = FocusNode();
  var _tab = CinemaTab.home;
  late final _tabEnter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 230),
    value: 1,
  );
  late final _tabEase = _tabEnter.drive(CurveTween(curve: Curves.easeOutCubic));
  late final _tabFade = _tabEase.drive(Tween<double>(begin: .80, end: 1));
  late final _tabOffset = _tabEase.drive(
    Tween<Offset>(begin: const Offset(0, .014), end: Offset.zero),
  );
  var _homeRefreshIndicator = GlobalKey<RefreshIndicatorState>();
  Object? _homeRefreshRequest;
  bool rememberLogin = true;
  bool restoring = true;
  bool _canRetryRestore = false;
  bool _deviceIdentityReady = false;
  bool _endingSession = false;
  bool _changingServer = false;
  bool _showSwitchProgress = false;
  bool get _loginBusy => busy || _endingSession || _changingServer;
  final server = TextEditingController(text: 'http://localhost:8096');
  final username = TextEditingController();
  final password = TextEditingController();
  List<JellyfinLibrary>? libraries;
  List<JellyfinItem> resumeItems = [];
  List<JellyfinItem> nextUpItems = [];
  String? dashboardWarning;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    api.onSessionExpired = _onSessionExpired;
    unawaited(_restoreLogin());
  }

  Future<void> _ensureDeviceIdentity() async {
    if (_deviceIdentityReady) return;
    final store = widget.sessionStore;
    if (_injectedApi == null && store is SecureSessionStore) {
      api.useStoredDeviceId(await store.loadOrCreateDeviceId());
    }
    _deviceIdentityReady = true;
  }

  Future<void> _restoreLogin() async {
    try {
      await _ensureDeviceIdentity();
      final saved = await _servers.load();
      if (saved == null || !mounted) return;
      server.text = saved.serverUrl;
      username.text = saved.username;
      saved.restoreOn(api);
      final views = await api.fetchLibraries();
      if (!mounted) return;
      setState(() => libraries = views);
      await _loadDashboard();
    } on JellyfinApiException catch (e) {
      api.logout();
      if (e.isAuthenticationFailure) {
        final cleared = await _clearRememberedSession();
        if (mounted) {
          setState(
            () =>
                error = cleared ? '登录已失效，请重新登录。' : '登录已失效，且清除保存的登录信息失败，请重新登录。',
          );
        }
      } else if (mounted) {
        setState(() {
          _canRetryRestore = true;
          error = '自动登录暂不可用：$e。已保留登录信息。';
        });
      }
    } catch (e) {
      api.logout();
      if (mounted) {
        setState(() {
          _canRetryRestore = true;
          error = '恢复会话失败：$e';
        });
      }
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  void _retryRestore() {
    if (_loginBusy || restoring) return;
    setState(() {
      restoring = true;
      error = null;
      _canRetryRestore = false;
    });
    unawaited(_restoreLogin());
  }

  Future<bool> _clearRememberedSession() async {
    try {
      await _servers.forgetActive();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _onSessionExpired() {
    // At startup/login the failed request is handled by its initiating flow.
    if (!mounted || libraries == null || _endingSession || _changingServer) {
      return;
    }
    unawaited(_finishSession(message: '登录已失效，请重新登录。'));
  }

  Future<void> signOut() => _finishSession(requestRevocation: true);

  Future<void> _finishSession({
    String? message,
    bool requestRevocation = false,
  }) async {
    if (!mounted || _endingSession) return;
    _endingSession = true;
    if (requestRevocation) {
      try {
        await api.logoutRemote();
      } catch (_) {
        message = '已在本机退出，但未能确认服务器登出。可在 Jellyfin 的设备管理中撤销此会话。';
      }
    }
    api.logout();
    if (mounted) {
      setState(() {
        _homeRefreshRequest = null;
        _homeCache.clear();
        libraries = null;
        _tab = CinemaTab.home;
        resumeItems = [];
        nextUpItems = [];
        dashboardWarning = null;
        password.clear();
        error = message;
        _canRetryRestore = false;
      });
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    // Clear persistent credentials even if the player needs time to stop.
    final cleared = await _clearRememberedSession();
    try {
      await widget.stopMusic();
    } catch (_) {
      // Engine shutdown failure does not restore an invalid credential.
    } finally {
      _endingSession = false;
      if (mounted) {
        setState(() {
          if (!cleared) {
            error = '${message ?? "已在本机退出。"}清除保存的登录信息失败。';
          }
        });
      }
    }
  }

  @override
  void dispose() {
    api.onSessionExpired = null;
    if (!identical(api, _initialApi)) api.dispose();
    if (_injectedApi == null) _initialApi.dispose();
    server.dispose();
    username.dispose();
    password.dispose();
    _homeScroll.dispose();
    _shellFocus.dispose();
    _searchFocus.dispose();
    _tabEnter.dispose();
    super.dispose();
  }

  Future<void> connect() => _signIn(() async {
        await api.login(username.text.trim(), password.text);
        return true;
      });

  Future<void> quickConnect() => _signIn(() async {
        final credentials = await showDialog<QuickConnectCredentials>(
          context: context,
          barrierDismissible: false,
          builder: (_) => QuickConnectDialog(api: api),
        );
        if (!mounted || credentials == null) return false;
        api.acceptQuickConnect(credentials);
        return true;
      });

  Future<void> _signIn(Future<bool> Function() authenticate) async {
    if (_loginBusy || restoring) return;
    final shouldRemember = rememberLogin;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await _ensureDeviceIdentity();
      if (!mounted) return;
      api.logout();
      api.setServer(server.text);
      if (!await authenticate() || !mounted) return;
      final views = await api.fetchLibraries();
      if (!mounted) return;
      username.text = api.username ?? '';
      password.clear();
      try {
        await _servers.activate(captureServerSession(api),
            remember: shouldRemember);
      } catch (storageError) {
        if (mounted) setState(() => error = '登录成功，但保存偏好失败：$storageError');
      }
      if (!mounted) return;
      setState(() {
        libraries = views;
        _canRetryRestore = false;
      });
      await _loadDashboard();
    } catch (e) {
      api.logout();
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _refreshHome() async {
    final token = api.token;
    if (token == null || _loginBusy || _homeRefreshRequest != null) return;
    final request = _homeRefreshRequest = Object();
    bool current() =>
        mounted &&
        !_endingSession &&
        identical(request, _homeRefreshRequest) &&
        api.token == token;

    if (error != null) setState(() => error = null);
    try {
      final views = await api.fetchLibraries();
      if (!current()) return;
      _homeCache.clear();
      setState(() => libraries = views);
      await Future.wait([
        _loadDashboard(),
        for (final library in views.where((view) => !view.isMusic).take(2))
          _settleFeaturedShelf(library),
      ]);
    } catch (e) {
      if (current()) setState(() => error = '首页刷新失败，可下拉重试：$e');
    } finally {
      if (identical(request, _homeRefreshRequest)) _homeRefreshRequest = null;
    }
  }

  Future<void> _settleFeaturedShelf(JellyfinLibrary library) async {
    try {
      await _homeCache.recent(library, () => fetchRecentShelf(api, library));
    } catch (_) {
      // The shelf itself shows an error and a retry action.
    }
  }

  Future<List<List<JellyfinItem>>> _fetchDashboard(JellyfinApi connection) =>
      Future.wait([connection.fetchResume(), connection.fetchNextUp()]);

  Future<void> _loadDashboard(
      [Future<List<List<JellyfinItem>>>? prefetched]) async {
    final connection = api;
    final session = connection.token;
    bool current() =>
        mounted && identical(api, connection) && api.token == session;
    try {
      final results = await (prefetched ?? _fetchDashboard(connection));
      if (current()) {
        setState(() {
          resumeItems = results[0];
          nextUpItems = results[1];
          dashboardWarning = null;
        });
      }
    } catch (e) {
      if (current()) {
        setState(() => dashboardWarning = '部分首页推荐加载失败：$e');
      }
    }
  }

  void _playMusic(JellyfinItem item, List<JellyfinItem> queue) =>
      widget.playMusic(api, item, queue);

  Future<void> openItem(JellyfinItem item, {bool fromHome = false}) async {
    if (item.isAudio) {
      _playMusic(item, [item]);
      return;
    }
    final music = item.type == 'MusicAlbum';
    final connection = api;
    final openDetails =
        (fromHome ? widget.openHomeDetails : null) ?? widget.openMediaDetails;
    await pushDesktopPage<void>(
      context,
      (_) => music
          ? MusicAlbumPage(
              api: connection,
              album: item,
              onPlay: (track, queue) =>
                  widget.playMusic(connection, track, queue))
          : openDetails(connection, item),
      mediaDetail: !music,
    );
    if (mounted &&
        identical(api, connection) &&
        !music &&
        !_endingSession &&
        libraries != null) {
      await _loadDashboard();
    }
  }

  @override
  Widget build(BuildContext context) => CinemaThemed(
        child: Builder(builder: (context) {
          if (restoring) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          return libraries == null ? _loginPage(context) : _libraryPage();
        }),
      );

  Widget _loginPage(BuildContext context) => Scaffold(
        body: CinemaGlassCanvas(
          child: Center(
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 450),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(Icons.live_tv_rounded,
                          color: CinemaGlassPalette.of(context).accent,
                          size: 70),
                      const SizedBox(height: 20),
                      Text(
                        'JELLYFIN CINEMA',
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '你的私人影视与音乐中心',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: CinemaGlassPalette.of(context).muted),
                      ),
                      const SizedBox(height: 35),
                      TextField(
                        controller: server,
                        enabled: !_loginBusy,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.dns_outlined),
                          labelText: '服务器地址',
                        ),
                      ),
                      const SizedBox(height: 13),
                      TextField(
                        controller: username,
                        enabled: !_loginBusy,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.person_outline),
                          labelText: '用户名',
                        ),
                      ),
                      const SizedBox(height: 13),
                      TextField(
                        controller: password,
                        enabled: !_loginBusy,
                        obscureText: true,
                        onSubmitted: (_) {
                          if (!_loginBusy) connect();
                        },
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.lock_outline),
                          labelText: '密码',
                        ),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('记住登录状态（Windows 安全存储）'),
                        value: rememberLogin,
                        onChanged: _loginBusy
                            ? null
                            : (value) =>
                                setState(() => rememberLogin = value ?? false),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _loginBusy ? null : connect,
                        icon: const Icon(Icons.login_rounded),
                        label: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_loginBusy ? '正在连接…' : '连接 Jellyfin'),
                        ),
                      ),
                      const SizedBox(height: 9),
                      OutlinedButton.icon(
                        onPressed: _loginBusy ? null : quickConnect,
                        icon: const Icon(Icons.phonelink_lock_rounded),
                        label: const Padding(
                          padding: EdgeInsets.all(10),
                          child: Text('快速连接'),
                        ),
                      ),
                      if (_servers.servers.isNotEmpty)
                        TextButton(
                          onPressed: _loginBusy ? null : _browseServers,
                          child: const Text('选择已添加的服务器'),
                        ),
                      if (_canRetryRestore)
                        TextButton.icon(
                          onPressed: _loginBusy ? null : _retryRestore,
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试自动登录'),
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Text(
                            error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error),
                          ),
                        ),
                      const SizedBox(height: 16),
                      Text(
                        '密码不会保存；勾选后仅访问令牌写入系统保护的安全存储。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12,
                            color: CinemaGlassPalette.of(context).muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  void _selectTab(CinemaTab tab) {
    if (_changingServer) return;
    if (tab != _tab) {
      _shellFocus.requestFocus();
      _animateTab();
      setState(() => _tab = tab);
    } else if (tab == CinemaTab.home && _homeScroll.hasClients) {
      unawaited(_homeScroll.animateTo(0,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOut));
    }
  }

  void _animateTab() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabEnter.value = 1;
    } else {
      _tabEnter.forward(from: 0);
    }
  }

  void _focusSearch() {
    if (_changingServer) return;
    if (_tab == CinemaTab.search) {
      _searchFocus.requestFocus();
      return;
    }
    _selectTab(CinemaTab.search);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tab == CinemaTab.search) _searchFocus.requestFocus();
    });
  }

  Widget _libraryPage() => CallbackShortcuts(
        bindings: {
          ...desktopSearchShortcuts(_focusSearch),
          const SingleActivator(LogicalKeyboardKey.f5): () {
            if (_tab == CinemaTab.home && !_changingServer) {
              unawaited(_homeRefreshIndicator.currentState?.show());
            }
          },
        },
        child: Focus(
          autofocus: true,
          focusNode: _shellFocus,
          child: CinemaHomeAtmosphere(
            source: api,
            active: _tab == CinemaTab.home,
            child: Stack(fit: StackFit.expand, children: [
              CinemaTabShell(
                key: ObjectKey(api),
                layout: CinemaBrowseLayout.desktop,
                backgroundColor: Colors.transparent,
                selected: _tab,
                onSelect: _selectTab,
                dockKey: const ValueKey('desktop-cinema-dock'),
                homeKey: const ValueKey('library-home'),
                librariesKey: const ValueKey('desktop-library-dock'),
                page: (_, tab) => ClipRect(
                  child: FadeTransition(
                    key: ValueKey('desktop-tab-enter-${tab.name}'),
                    opacity: _tabFade,
                    child: SlideTransition(
                      position: _tabOffset,
                      child: RepaintBoundary(
                        child: switch (tab) {
                          CinemaTab.home => _homePage(),
                          CinemaTab.libraries =>
                            _serverLibraryPage(embedded: true),
                          CinemaTab.settings => DesktopSettingsPage(
                              windows: Platform.isWindows,
                              onSignOut: signOut,
                              embedded: true,
                            ),
                          CinemaTab.search => DesktopSearchPage(
                              api: api,
                              onOpen: openItem,
                              onPlay: _playMusic,
                              embedded: true,
                              inputFocus: _searchFocus,
                            ),
                        },
                      ),
                    ),
                  ),
                ),
              ),
              if (_changingServer)
                const ModalBarrier(
                  key: ValueKey('desktop-server-switch-barrier'),
                  dismissible: false,
                ),
              if (_showSwitchProgress)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    semanticsLabel: '正在连接 Jellyfin 服务器',
                  ),
                ),
            ]),
          ),
        ),
      );

  Widget _homePage() {
    final notices = [error, dashboardWarning].nonNulls;
    final serverName =
        api.serverName ?? Uri.tryParse(api.baseUrl)?.host ?? 'Jellyfin';
    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
          key: _homeRefreshIndicator,
          edgeOffset: 54,
          semanticsLabel: '刷新首页',
          onRefresh: _refreshHome,
          child: ScreenLibraryView(
            key: PageStorageKey(api),
            libraries: libraries!,
            homeCache: _homeCache,
            homeScrollController: _homeScroll,
            api: api,
            refreshRevision: 0,
            resume: resumeItems,
            upNext: nextUpItems,
            warning: notices.isEmpty ? null : notices.join('\n'),
            heroHeaderInset: 62,
            onOpen: (item) => openItem(item, fromHome: true),
            onPlay: _playFromWatchShelf,
            onNavigate: _openLibraryById,
          ),
        ),
        Positioned(
          top: 8,
          left: 20,
          right: 20,
          child: Align(
            alignment: Alignment.centerLeft,
            child: ServerSwitcher(
              currentName: serverName,
              activeUrl: _servers.activeUrl,
              servers: _servers.servers,
              onSelect: (entry) => unawaited(_changeServer(entry)),
              onManage: _browseServers,
              avatar: DesktopServerAvatar(key: ObjectKey(api), api: api),
              tooltip: '切换 Jellyfin 服务器 · $serverName',
            ),
          ),
        ),
      ],
    );
  }

  Widget _serverLibraryPage({bool embedded = false}) => ServerLibraryPage(
        servers: _servers.servers,
        activeUrl: libraries == null ? null : _servers.activeUrl,
        onAdd: () => unawaited(_changeServer()),
        onSelect: (entry) => unawaited(_changeServer(entry)),
        embedded: embedded,
        compactHeader: embedded,
        desktopLayout: true,
      );

  void _browseServers() {
    if (_changingServer || _endingSession) return;
    if (libraries != null) {
      _selectTab(CinemaTab.libraries);
    } else {
      unawaited(pushDesktopPage<void>(
        context,
        (_) => _serverLibraryPage(),
      ));
    }
  }

  Future<void> _changeServer([SavedSession? entry]) async {
    if (_loginBusy || restoring) return;
    if (entry != null &&
        libraries != null &&
        entry.serverUrl == _servers.activeUrl) {
      _selectTab(CinemaTab.home);
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    setState(() => _changingServer = true);
    Timer? progressDelay;
    void showProgressIfSlow() {
      progressDelay = Timer(const Duration(milliseconds: 250), () {
        if (mounted) setState(() => _showSwitchProgress = true);
      });
    }

    final target = api.newConnection();
    var adopted = false;
    try {
      List<JellyfinLibrary>? views;
      var remember = entry == null || _servers.isRemembered(entry);
      if (entry != null) {
        showProgressIfSlow();
        try {
          entry.restoreOn(target);
          views = await target.fetchLibraries();
        } on JellyfinApiException catch (error) {
          if (!error.isAuthenticationFailure) rethrow;
          // Reauthenticate only the selected server, leaving the old one live.
        }
      }
      if (!mounted) return;
      if (views == null) {
        progressDelay?.cancel();
        if (_showSwitchProgress) setState(() => _showSwitchProgress = false);
        final result = await showServerLogin(
          context,
          api: target,
          reconnect: entry,
          offerRemember: true,
          rememberByDefault: remember,
          prepare: (address, _) async => target.setServer(address),
        );
        if (result == null || !mounted) return;
        views = result.libraries;
        remember = result.remember;
        showProgressIfSlow();
      }
      // Keep the currently displayed page in place while warming the new
      // home. A slow optional shelf must not hold up the server switch.
      target.onSessionExpired = () {}; // Invalidate only the candidate.
      final home = await _prepareServerHome(target, views);
      if (!mounted) return;
      if (target.token == null) {
        throw const JellyfinApiException('认证失败或登录已失效',
            kind: JellyfinFailureKind.unauthorized);
      }
      String? warning;
      try {
        await _servers.activate(captureServerSession(target),
            remember: remember);
      } catch (_) {
        warning = '已连接，但未能保存服务器登录信息。';
      }
      if (!mounted) return;
      try {
        await widget.stopMusic();
      } catch (_) {
        // Do not lose a valid login if the player fails to stop cleanly.
      }
      if (!mounted) return;
      final old = api;
      old.onSessionExpired = null;
      old.logout();
      if (!identical(old, _initialApi)) old.dispose();
      target.onSessionExpired = _onSessionExpired;
      if (_homeScroll.hasClients) _homeScroll.jumpTo(0);
      server.text = target.baseUrl;
      username.text = target.username ?? '';
      password.clear();
      if (_tab == CinemaTab.home) {
        _tabEnter.value = 1;
      } else {
        _animateTab();
      }
      setState(() {
        api = target;
        _tab = CinemaTab.home;
        libraries = views;
        resumeItems = home.items?[0] ?? [];
        nextUpItems = home.items?[1] ?? [];
        _homeRefreshRequest = null;
        _homeRefreshIndicator = GlobalKey<RefreshIndicatorState>();
        _homeCache = home.cache;
        dashboardWarning = null;
        error = warning;
        _canRetryRestore = false;
      });
      adopted = true;
      Navigator.of(context).popUntil((route) => route.isFirst);
      if (home.items == null) unawaited(_loadDashboard(home.dashboard));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(serverConnectionError(error))),
        );
      }
    } finally {
      progressDelay?.cancel();
      _changingServer = false;
      if (!adopted) {
        target.logout();
        target.dispose();
      }
      if (mounted) {
        setState(() => _showSwitchProgress = false);
        if (api.token == null) _onSessionExpired();
      }
    }
  }

  Future<({
    ScreenLibraryHomeCache cache,
    Future<List<List<JellyfinItem>>> dashboard,
    List<List<JellyfinItem>>? items,
  })> _prepareServerHome(
      JellyfinApi connection, List<JellyfinLibrary> views) async {
    final cache = ScreenLibraryHomeCache();
    final dashboard = _fetchDashboard(connection);
    List<List<JellyfinItem>>? items;
    final pending = [
      dashboard.then<void>((value) {
        items = value;
      }, onError: (Object _) {}),
      for (final library in views.where((view) => !view.isMusic).take(2))
        cache
            .recent(library, () => fetchRecentShelf(connection, library))
            .then<void>((_) {}, onError: (Object _) {}),
    ];
    await Future.wait(pending)
        .then<void>((_) {})
        .timeout(const Duration(milliseconds: 700), onTimeout: () {});
    return (cache: cache, dashboard: dashboard, items: items);
  }

  void _openLibraryById(String id) {
    final library = libraries?.where((entry) => entry.id == id).firstOrNull;
    if (library != null) _openLibrary(library);
  }

  void _openLibrary(JellyfinLibrary library) {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => _CatalogPage(
        api: api,
        library: library,
        onOpen: openItem,
        onPlay: _playFromWatchShelf,
        playMusic: _playMusic,
        onSearch: (open) => _openScopedSearch(library, open),
      ),
    )));
  }

  void _openScopedSearch(
    JellyfinLibrary library,
    ValueChanged<JellyfinItem> onOpen,
  ) {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DesktopSearchPage(
        api: api,
        library: library,
        onOpen: onOpen,
        onPlay: _playMusic,
      ),
    )));
  }

  Future<void> _playFromWatchShelf(JellyfinItem item) async {
    if (!item.playable || item.isAudio) return;
    await pushVideoPlayback<void>(context, (_) => widget.openVideo(api, item));
    if (mounted && !_endingSession && libraries != null) await _loadDashboard();
  }
}

class _CatalogPage extends StatefulWidget {
  const _CatalogPage({
    required this.api,
    required this.library,
    required this.onOpen,
    required this.onPlay,
    required this.playMusic,
    required this.onSearch,
  });

  final JellyfinApi api;
  final JellyfinLibrary library;
  final Future<void> Function(JellyfinItem) onOpen, onPlay;
  final PlayMusic playMusic;
  final void Function(ValueChanged<JellyfinItem>) onSearch;

  @override
  State<_CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<_CatalogPage> {
  int _revision = 0;

  void _search() =>
      widget.onSearch((item) => unawaited(_view(widget.onOpen, item)));

  Future<void> _view(
      Future<void> Function(JellyfinItem) action, JellyfinItem item) async {
    await action(item);
    if (mounted && widget.api.token != null && !widget.library.isMusic) {
      setState(() => _revision++);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: desktopSearchShortcuts(_search),
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: CinemaPalette.libraryCanvas,
            appBar: AppBar(
              title: Text(widget.library.name),
              actions: [
                IconButton(
                  tooltip: '搜索此媒体库',
                  icon: const Icon(Icons.search_rounded),
                  onPressed: _search,
                ),
              ],
            ),
            body: widget.library.isMusic
                ? MusicLibraryView(
                    library: widget.library,
                    showLibraryTitle: false,
                    api: widget.api,
                    onOpen: (item) => _view(widget.onOpen, item),
                    onPlay: widget.playMusic,
                  )
                : ScreenLibraryView(
                    libraries: const [],
                    selectedLibrary: widget.library,
                    showLibraryTitle: false,
                    api: widget.api,
                    refreshRevision: _revision,
                    resume: const [],
                    upNext: const [],
                    onOpen: (item) => _view(widget.onOpen, item),
                    onPlay: (item) => _view(widget.onPlay, item),
                    onNavigate: (_) {},
                  ),
          ),
        ),
      );
}

import 'dart:async';
import 'dart:io' show Platform;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_browse.dart';
import 'cinema_palette.dart';
import 'desktop_menu_page.dart';
import 'desktop_search_page.dart';
import 'desktop_settings_page.dart';
import 'jellyfin_api.dart';
import 'music_library_view.dart';
import 'quick_connect_dialog.dart';
import 'screen_library_data.dart';
import 'screen_library_view.dart';
import 'session_store.dart';
import 'video_playback_route.dart';

typedef LibraryRoute = Widget Function(JellyfinApi api, JellyfinItem item);
typedef LibraryMusicAction = void Function(
  JellyfinApi api,
  JellyfinItem track,
  List<JellyfinItem> queue,
);

const _accent = CinemaPalette.accent;

/// Owns sign-in, dashboard, media browsing and search. Playback entry points
/// are wired by the app, so browsing does not depend on a playback engine.
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.openMediaDetails,
    required this.openVideo,
    required this.playMusic,
    required this.stopMusic,
    this.api,
    this.sessionStore = const SecureSessionStore(),
  });

  final LibraryRoute openMediaDetails, openVideo;
  final LibraryMusicAction playMusic;
  final Future<void> Function() stopMusic;
  final JellyfinApi? api;
  final SessionStore sessionStore;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  late final api = widget.api ?? JellyfinApi();
  SessionStore get sessions => widget.sessionStore;
  final _homeCache = ScreenLibraryHomeCache();
  final _homeScroll = DesktopHomeScrollController();
  final _homeRefreshIndicator = GlobalKey<RefreshIndicatorState>();
  Object? _homeRefreshRequest;
  bool rememberLogin = true;
  bool restoring = true;
  bool _canRetryRestore = false;
  bool _deviceIdentityReady = false;
  bool _endingSession = false;
  bool get _loginBusy => busy || _endingSession;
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
    final store = sessions;
    if (widget.api == null && store is SecureSessionStore) {
      api.useStoredDeviceId(await store.loadOrCreateDeviceId());
    }
    _deviceIdentityReady = true;
  }

  Future<void> _restoreLogin() async {
    try {
      await _ensureDeviceIdentity();
      final saved = await sessions.load();
      if (saved == null || !mounted) return;
      server.text = saved.serverUrl;
      username.text = saved.username;
      api.restoreSession(
        serverUrl: saved.serverUrl,
        savedToken: saved.token,
        savedUserId: saved.userId,
        savedUsername: saved.username,
      );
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
      await sessions.clear();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _onSessionExpired() {
    // At startup/login the failed request is handled by its initiating flow.
    if (!mounted || libraries == null || _endingSession) return;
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
    api.dispose();
    server.dispose();
    username.dispose();
    password.dispose();
    _homeScroll.dispose();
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
        if (shouldRemember) {
          await sessions.save(
            SavedSession(
              serverUrl: api.baseUrl,
              userId: api.userId!,
              username: api.username ?? '',
              token: api.token!,
            ),
          );
        } else {
          await sessions.clear();
        }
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

  Future<void> _loadDashboard() async {
    final session = api.token;
    try {
      final results = await Future.wait([api.fetchResume(), api.fetchNextUp()]);
      if (mounted && api.token == session) {
        setState(() {
          resumeItems = results[0];
          nextUpItems = results[1];
          dashboardWarning = null;
        });
      }
    } catch (e) {
      if (mounted && api.token == session) {
        setState(() => dashboardWarning = '部分首页推荐加载失败：$e');
      }
    }
  }

  void _playMusic(JellyfinItem item, List<JellyfinItem> queue) =>
      widget.playMusic(api, item, queue);

  Future<void> openItem(JellyfinItem item) async {
    if (item.isAudio) {
      _playMusic(item, [item]);
      return;
    }
    final music = item.type == 'MusicAlbum';
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => music
            ? MusicAlbumPage(api: api, album: item, onPlay: _playMusic)
            : widget.openMediaDetails(api, item),
      ),
    );
    if (mounted && !music && !_endingSession && libraries != null) {
      await _loadDashboard();
    }
  }

  @override
  Widget build(BuildContext context) => restoring
      ? const Scaffold(body: Center(child: CircularProgressIndicator()))
      : libraries == null
          ? _loginPage()
          : _libraryPage();

  Widget _loginPage() => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.live_tv_rounded, color: _accent, size: 70),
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
                    const Text(
                      '你的私人影视与音乐中心',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white60),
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
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    const SizedBox(height: 16),
                    const Text(
                      '密码不会保存；勾选后仅访问令牌写入系统保护的安全存储。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.white38),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _libraryPage() {
    final notices = [error, dashboardWarning].nonNulls;
    return CallbackShortcuts(
      bindings: {
        ...desktopSearchShortcuts(_openSearch),
        const SingleActivator(LogicalKeyboardKey.f5): () {
          unawaited(_homeRefreshIndicator.currentState?.show());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: CinemaPalette.libraryCanvas,
          bottomNavigationBar: CinemaDock(
            key: const ValueKey('desktop-cinema-dock'),
            layout: CinemaBrowseLayout.desktop,
            selected: 0,
            onHome: () {
              if (_homeScroll.hasClients) {
                unawaited(_homeScroll.animateTo(0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut));
              }
            },
            onLibraries: _browseLibraries,
            onSettings: _openSettings,
            onSearch: _openSearch,
            homeKey: const ValueKey('library-home'),
            librariesKey: const ValueKey('desktop-library-dock'),
          ),
          body: Stack(
            fit: StackFit.expand,
            children: [
              RefreshIndicator(
                key: _homeRefreshIndicator,
                edgeOffset: 54,
                semanticsLabel: '刷新首页',
                onRefresh: _refreshHome,
                child: ScreenLibraryView(
                  libraries: libraries!,
                  homeCache: _homeCache,
                  homeScrollController: _homeScroll,
                  api: api,
                  refreshRevision: 0,
                  resume: resumeItems,
                  upNext: nextUpItems,
                  warning: notices.isEmpty ? null : notices.join('\n'),
                  heroHeaderInset: 62,
                  onOpen: openItem,
                  onPlay: _playFromWatchShelf,
                  onNavigate: _openLibraryById,
                  onBrowseLibraries: _browseLibraries,
                ),
              ),
              Positioned(
                top: 8,
                left: 20,
                right: 20,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: CinemaServerBadge(
                    name: api.serverName ??
                        Uri.tryParse(api.baseUrl)?.host ??
                        'Jellyfin',
                    onPressed: _openSettings,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _browseLibraries() {
    final views = libraries!;
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DesktopMenuPage(
        title: '媒体库',
        children: [
          if (views.isEmpty) const ListTile(title: Text('当前账号没有可浏览的媒体库。')),
          for (final library in views)
            ListTile(
              key: ValueKey('library-${library.id}'),
              leading: Icon(cinemaLibraryIcon(library)),
              title: Text(library.name),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _openLibrary(library),
            ),
        ],
      ),
    )));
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
        onSearch: (open) => _openSearch(library: library, onOpen: open),
      ),
    )));
  }

  void _openSettings() {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DesktopSettingsPage(
        windows: Platform.isWindows,
        onSignOut: signOut,
      ),
    )));
  }

  void _openSearch({
    JellyfinLibrary? library,
    ValueChanged<JellyfinItem>? onOpen,
  }) {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DesktopSearchPage(
        api: api,
        library: library,
        onOpen: onOpen ?? openItem,
        onPlay: _playMusic,
      ),
    )));
  }

  Future<void> _playFromWatchShelf(JellyfinItem item) async {
    if (!item.playable || item.isAudio) return;
    await Navigator.of(context)
        .push(VideoPlaybackRoute(builder: (_) => widget.openVideo(api, item)));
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

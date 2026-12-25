import 'dart:async';
import 'dart:io' show Platform;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_browse.dart';
import 'cinema_palette.dart';
import 'jellyfin_api.dart';
import 'music_library_view.dart';
import 'playback_preferences.dart';
import 'quick_connect_dialog.dart';
import 'session_store.dart';
import 'screen_library_view.dart';
import 'screen_library_data.dart';
import 'video_buffer_profile.dart';
import 'video_playback_route.dart';

typedef LibraryRoute = Widget Function(JellyfinApi api, JellyfinItem item);
typedef LibraryMusicAction = void Function(
  JellyfinApi api,
  JellyfinItem track,
  List<JellyfinItem> queue,
);

const _panel = CinemaPalette.panel;
const _accent = CinemaPalette.accent;
const _line = CinemaPalette.line;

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
  int _musicRevision = 0;
  int _videoLibraryRevision = 0;
  final _homeCache = ScreenLibraryHomeCache();
  bool rememberLogin = true;
  bool restoring = true;
  bool _canRetryRestore = false;
  bool _deviceIdentityReady = false;
  bool _endingSession = false;
  bool get _loginBusy => busy || _endingSession;
  final server = TextEditingController(text: 'http://localhost:8096');
  final username = TextEditingController();
  final password = TextEditingController();
  final search = TextEditingController();
  final searchFocus = FocusNode();
  List<JellyfinLibrary>? libraries;
  String? _selectedLibraryId;
  JellyfinLibrary? get _currentLibrary => libraries
      ?.where((library) => library.id == _selectedLibraryId)
      .firstOrNull;
  bool get _musicSelected => _currentLibrary?.isMusic == true;
  List<JellyfinItem> resumeItems = [];
  List<JellyfinItem> nextUpItems = [];
  String? dashboardWarning;
  String? error;
  bool busy = false;
  Timer? _searchDebounce;
  int _searchVersion = 0;
  bool searching = false;
  bool searchMoreBusy = false;
  String? searchError;
  List<JellyfinItem> searchResults = [];
  int? searchTotal;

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
    unawaited(_finishSession(message: '登录已失效，请重新登录。', returnToLogin: true));
  }

  Future<void> signOut() =>
      _finishSession(requestRevocation: true, returnToLogin: false);

  Future<void> _finishSession({
    String? message,
    bool requestRevocation = false,
    required bool returnToLogin,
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
    _clearSearch();
    if (mounted) {
      setState(() {
        _homeCache.clear();
        libraries = null;
        resumeItems = [];
        nextUpItems = [];
        _selectedLibraryId = null;
        search.clear();
        dashboardWarning = null;
        password.clear();
        error = message;
        _canRetryRestore = false;
      });
      if (returnToLogin) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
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
    _searchDebounce?.cancel();
    api.onSessionExpired = null;
    api.dispose();
    server.dispose();
    username.dispose();
    password.dispose();
    search.dispose();
    searchFocus.dispose();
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

  Future<void> refresh() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final views = await api.fetchLibraries();
      if (!mounted || _endingSession) return;
      setState(() {
        libraries = views;
        if (_selectedLibraryId != null && _currentLibrary == null) {
          _selectedLibraryId = null;
          _clearSearch();
          search.clear();
        }
      });
      await _loadDashboard();
    } catch (e) {
      if (mounted && libraries != null) setState(() => error = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          _homeCache.clear();
          _videoLibraryRevision++;
          _musicRevision++;
        });
      }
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

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchVersion++;
    searchResults = [];
    searchError = null;
    searchTotal = null;
    searching = false;
    searchMoreBusy = false;
  }

  void _searchChanged(String value) {
    _clearSearch();
    setState(() => searching = value.trim().isNotEmpty);
    if (!searching) return;
    final version = _searchVersion;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_fetchSearchPage(version: version, reset: true));
    });
  }

  Future<void> _fetchSearchPage({
    required int version,
    required bool reset,
  }) async {
    if (version != _searchVersion || api.userId == null) return;
    if (!reset && (searching || searchMoreBusy)) return;
    final term = search.text.trim();
    if (term.isEmpty) return;
    final offset = reset ? 0 : searchResults.length;
    setState(() {
      if (reset) {
        searching = true;
      } else {
        searchMoreBusy = true;
      }
      searchError = null;
    });
    try {
      final page = await api.searchItems(
        term,
        startIndex: offset,
        types: _currentLibrary?.searchTypes ?? JellyfinLibrary.allSearchTypes,
        parentId: _currentLibrary?.id,
        includeFileName: true,
      );
      if (!mounted || version != _searchVersion) return;
      setState(() {
        if (reset) {
          searchResults = page.items;
        } else {
          final ids = searchResults.map((i) => i.id).toSet();
          searchResults = [
            ...searchResults,
            ...page.items.where((i) => ids.add(i.id)),
          ];
        }
        searchTotal = page.total ??
            (page.items.length < 48 ? searchResults.length : null);
      });
    } catch (e) {
      if (mounted && version == _searchVersion) {
        setState(() => searchError = '服务器搜索失败：$e');
      }
    } finally {
      if (mounted && version == _searchVersion) {
        setState(() {
          searching = false;
          searchMoreBusy = false;
        });
      }
    }
  }

  void _playMusic(JellyfinItem item, List<JellyfinItem> queue) =>
      widget.playMusic(api, item, queue);

  Future<void> openItem(JellyfinItem item) async {
    if (item.isAudio) {
      final songs = searchResults.where((entry) => entry.isAudio).toList();
      _playMusic(
        item,
        songs.any((entry) => entry.id == item.id) ? songs : [item],
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => item.type == 'MusicAlbum'
            ? MusicAlbumPage(api: api, album: item, onPlay: _playMusic)
            : widget.openMediaDetails(api, item),
      ),
    );
    if (mounted && !_musicSelected) await _refreshAfterViewing();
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
    final term = search.text.trim().toLowerCase();
    final filtered = searchResults;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f5): () {
          unawaited(refresh());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: CinemaPalette.libraryCanvas,
          bottomNavigationBar: Builder(
            builder: (context) => CinemaDock(
              key: const ValueKey('desktop-cinema-dock'),
              layout: CinemaBrowseLayout.desktop,
              selected: term.isNotEmpty
                  ? 3
                  : _currentLibrary == null
                      ? 0
                      : 1,
              onHome: () => _selectLibrary(null),
              onLibraries: _browseLibraries,
              onSettings: () => Scaffold.of(context).openDrawer(),
              onSearch: searchFocus.requestFocus,
              homeKey: const ValueKey('library-home'),
              librariesKey: const ValueKey('desktop-library-dock'),
            ),
          ),
          drawer: Drawer(
            backgroundColor: CinemaPalette.librarySidebar,
            width: 264,
            child: Builder(builder: (context) => _librarySettings(context)),
          ),
          body: LayoutBuilder(
            builder: (context, size) {
              final overlay = _currentLibrary == null &&
                  term.isEmpty &&
                  !busy &&
                  error == null;
              final compact = size.maxWidth < 700;
              final toolbar = _libraryToolbar(context, compact: compact);
              return Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!overlay) const SizedBox(height: 63),
                      if (busy) const LinearProgressIndicator(minHeight: 2),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.wifi_off_rounded,
                                size: 18,
                                color: Colors.orangeAccent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  error!,
                                  style: const TextStyle(
                                    color: Colors.orangeAccent,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: busy ? null : refresh,
                                icon: const Icon(Icons.refresh),
                                label: const Text('重试连接'),
                              ),
                            ],
                          ),
                        ),
                      if (searching)
                        const LinearProgressIndicator(minHeight: 2),
                      if (searchError != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  searchError!,
                                  style: const TextStyle(
                                    color: Colors.orangeAccent,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => _fetchSearchPage(
                                  version: _searchVersion,
                                  reset: true,
                                ),
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        ),
                      if (_musicSelected && term.isEmpty)
                        Expanded(
                          child: MusicLibraryView(
                            key: ValueKey((
                              _musicRevision,
                              _currentLibrary?.id,
                            )),
                            library: _currentLibrary,
                            api: api,
                            onOpen: openItem,
                            onPlay: _playMusic,
                          ),
                        )
                      else if (term.isEmpty)
                        Expanded(
                          child: ScreenLibraryView(
                            libraries: libraries!,
                            selectedLibrary: _currentLibrary,
                            homeCache: _homeCache,
                            api: api,
                            refreshRevision: _videoLibraryRevision,
                            resume: resumeItems,
                            upNext: nextUpItems,
                            warning: dashboardWarning,
                            heroHeaderInset: overlay ? 62 : 0,
                            onOpen: openItem,
                            onPlay: _playFromWatchShelf,
                            onNavigate: _selectLibrary,
                            onBrowseLibraries: _browseLibraries,
                          ),
                        )
                      else
                        Expanded(
                          child: ListView(
                            children: [
                              if (filtered.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    28,
                                    22,
                                    28,
                                    0,
                                  ),
                                  child: Text(
                                    '匹配媒体 · ${filtered.length} 项',
                                    style:
                                        Theme.of(context).textTheme.titleLarge,
                                  ),
                                ),
                              if (filtered.isEmpty &&
                                  !searching &&
                                  searchError == null)
                                Padding(
                                  padding: const EdgeInsets.all(32),
                                  child: Center(child: Text('服务器上没有匹配的媒体')),
                                )
                              else if (_musicSelected) ...[
                                for (final item in filtered)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 28,
                                    ),
                                    child: MusicTrackRow(
                                      api: api,
                                      item: item,
                                      showFileName: true,
                                      onTap: () => openItem(item),
                                    ),
                                  ),
                              ] else
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    28,
                                    16,
                                    28,
                                    28,
                                  ),
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final columns =
                                          (constraints.maxWidth / 168)
                                              .floor()
                                              .clamp(1, 9);
                                      return GridView.builder(
                                        shrinkWrap: true,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: columns,
                                          childAspectRatio: .61,
                                          mainAxisSpacing: 24,
                                          crossAxisSpacing: 18,
                                        ),
                                        itemCount: filtered.length,
                                        itemBuilder: (_, index) => _MediaTile(
                                          api: api,
                                          item: filtered[index],
                                          onTap: () =>
                                              openItem(filtered[index]),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              if (term.isNotEmpty && filtered.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    28,
                                    0,
                                    28,
                                    28,
                                  ),
                                  child: Center(
                                    child: searchMoreBusy
                                        ? const CircularProgressIndicator()
                                        : TextButton.icon(
                                            onPressed: searchTotal != null &&
                                                    filtered.length >=
                                                        searchTotal!
                                                ? null
                                                : () => _fetchSearchPage(
                                                      version: _searchVersion,
                                                      reset: false,
                                                    ),
                                            icon: const Icon(Icons.expand_more),
                                            label: Text(
                                              searchTotal == null
                                                  ? '加载更多结果'
                                                  : '已显示 ${filtered.length} / $searchTotal · 加载更多',
                                            ),
                                          ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  Positioned(top: 0, left: 0, right: 0, child: toolbar),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _editVideoCache() async {
    final form = GlobalKey<FormState>();
    var size = PlaybackPreferences.videoCacheMiB;
    final result = await showDialog<int>(
      context: context,
      builder: (dialog) {
        void save() {
          if (!form.currentState!.validate()) return;
          form.currentState!.save();
          Navigator.pop(dialog, size);
        }

        return AlertDialog(
          title: const Text('高码率缓存'),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: size?.toString(),
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: '预读缓存上限（MiB）',
                helperText: '1–1024 MiB，下次打开视频生效',
              ),
              validator: (value) =>
                  VideoBufferProfile.isValid(int.tryParse(value ?? ''))
                      ? null
                      : '请输入 1–1024 的整数',
              onSaved: (value) => size = int.tryParse(value ?? ''),
              onFieldSubmitted: (_) => save(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, 0),
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: save, child: const Text('保存')),
          ],
        );
      },
    );
    if (!mounted || result == null) return;
    setState(
        () => PlaybackPreferences.videoCacheMiB = result == 0 ? null : result);
  }

  Widget _librarySettings(BuildContext context) {
    final cache = PlaybackPreferences.videoCacheMiB;
    return SizedBox(
      width: 264,
      child: Container(
        decoration: const BoxDecoration(
          color: CinemaPalette.librarySidebar,
          border: Border(right: BorderSide(color: _line)),
        ),
        padding: const EdgeInsets.fromLTRB(9, 16, 9, 14),
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 12, bottom: 20),
                child: Row(
                  children: [
                    Icon(
                      Icons.play_circle_outline_rounded,
                      color: CinemaPalette.libraryAccent,
                      size: 20,
                    ),
                    SizedBox(width: 9),
                    Text(
                      'CINEMA',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              if (Platform.isWindows)
                PopupMenuButton<VideoAudioMenuAction>(
                  tooltip: '视频音频输出模式',
                  child: ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    title: const Text('视频音频输出', style: TextStyle(fontSize: 13)),
                    subtitle: Text(
                      PlaybackPreferences.videoHdmiPassthrough
                          ? 'HDMI 直通已启用'
                          : PlaybackPreferences.videoAudioAccess.label,
                      style: const TextStyle(fontSize: 10),
                    ),
                    trailing: const Icon(Icons.expand_more_rounded),
                  ),
                  onSelected: (option) => setState(() {
                    switch (option) {
                      case VideoAudioMenuAction.shared:
                        PlaybackPreferences.videoAudioAccess =
                            VideoAudioAccess.shared;
                      case VideoAudioMenuAction.exclusive:
                        PlaybackPreferences.videoAudioAccess =
                            VideoAudioAccess.exclusive;
                      case VideoAudioMenuAction.toggleHdmiPassthrough:
                        PlaybackPreferences.videoHdmiPassthrough =
                            !PlaybackPreferences.videoHdmiPassthrough;
                    }
                  }),
                  itemBuilder: (_) => [
                    for (final mode in VideoAudioAccess.values)
                      CheckedPopupMenuItem(
                        checked: PlaybackPreferences.videoAudioAccess == mode,
                        value: mode == VideoAudioAccess.exclusive
                            ? VideoAudioMenuAction.exclusive
                            : VideoAudioMenuAction.shared,
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(mode.label),
                          subtitle: Text(
                            mode == VideoAudioAccess.exclusive
                                ? 'PCM 独占请求；下一次打开视频生效'
                                : 'PCM 共享模式；不切换直通开关',
                          ),
                        ),
                      ),
                    const PopupMenuDivider(),
                    CheckedPopupMenuItem(
                      value: VideoAudioMenuAction.toggleHdmiPassthrough,
                      checked: PlaybackPreferences.videoHdmiPassthrough,
                      child: const ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('HDMI 码流直通'),
                        subtitle: Text('仅推荐用于支持的功放或回音壁；下次打开视频生效'),
                      ),
                    ),
                  ],
                ),
              if (Platform.isWindows)
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  title: const Text('高码率缓存', style: TextStyle(fontSize: 13)),
                  subtitle: Text(
                    cache == null ? '默认缓存' : '$cache MiB',
                    style: const TextStyle(fontSize: 10),
                  ),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: _editVideoCache,
                ),
              SwitchListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                title: const Text('硬件解码', style: TextStyle(fontSize: 13)),
                subtitle: const Text(
                  '切换后对新播放生效',
                  style: TextStyle(fontSize: 10),
                ),
                value: PlaybackPreferences.hardwareAcceleration,
                onChanged: (v) => setState(
                  () => PlaybackPreferences.hardwareAcceleration = v,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  api.serverName ?? 'Jellyfin',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(signOut());
                },
                icon: const Icon(Icons.logout),
                label: const Text('退出登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _libraryToolbar(BuildContext context, {required bool compact}) {
    final searchBox = SizedBox(
      width: compact ? 150 : 210,
      child: TextField(
        controller: search,
        focusNode: searchFocus,
        onChanged: _searchChanged,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded, size: 18),
          hintText: '搜索',
          isDense: true,
          filled: true,
          fillColor: const Color(0xDD34414C),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: BorderSide.none,
          ),
          contentPadding:
              const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 10 : 20, 8, compact ? 10 : 20, 8),
      child: Row(
        children: [
          Flexible(
            child: CinemaServerBadge(
              name: api.serverName ??
                  Uri.tryParse(api.baseUrl)?.host ??
                  'Jellyfin',
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
          if (_currentLibrary case final library?) ...[
            const SizedBox(width: 10),
            Flexible(
              child: Text(library.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
          const Spacer(),
          searchBox,
          const SizedBox(width: 5),
          IconButton.filledTonal(
            tooltip: '刷新媒体库',
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Future<void> _browseLibraries() async {
    final views = libraries!;
    final chosen = await showDialog<JellyfinLibrary>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('资源库'),
        children: [
          if (views.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Text('当前账号没有可浏览的媒体库。'),
            ),
          for (final library in views)
            ListTile(
              key: ValueKey('library-${library.id}'),
              selected: library.id == _selectedLibraryId,
              leading: Icon(cinemaLibraryIcon(library)),
              title: Text(library.name),
              onTap: () => Navigator.pop(dialog, library),
            ),
        ],
      ),
    );
    if (mounted && chosen != null) _selectLibrary(chosen.id);
  }

  Future<void> _playFromWatchShelf(JellyfinItem item) async {
    if (!item.playable || item.isAudio) return;
    await Navigator.of(context)
        .push(VideoPlaybackRoute(builder: (_) => widget.openVideo(api, item)));
    if (mounted) await _refreshAfterViewing();
  }

  Future<void> _refreshAfterViewing() async {
    if (_currentLibrary != null && !_musicSelected) {
      setState(() => _videoLibraryRevision++);
    }
    // Resume and Next Up change as you watch; the server libraries and their
    // recently added items do not need to be downloaded again on return.
    await _loadDashboard();
  }

  void _selectLibrary(String? id) {
    _clearSearch();
    setState(() {
      _selectedLibraryId = id;
      search.clear();
    });
  }
}

class _MediaTile extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  final VoidCallback onTap;
  const _MediaTile({
    required this.api,
    required this.item,
    required this.onTap,
  });
  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  bool hovered = false;
  JellyfinApi get api => widget.api;
  JellyfinItem get item => widget.item;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: widget.onTap,
        onHover: (value) => setState(() => hovered = value),
        mouseCursor: SystemMouseCursors.click,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      api.imageUrl(item.id).toString(),
                      headers: api.mediaHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Container(
                        color: _panel,
                        child: Icon(
                          item.type == 'MusicAlbum' ? Icons.album : Icons.movie,
                          size: 54,
                          color: Colors.white24,
                        ),
                      ),
                    ),
                  ),
                  if (hovered)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: _accent, width: 2),
                          borderRadius: BorderRadius.circular(12),
                          gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Color(0xA6000000)],
                          ),
                        ),
                        child: Align(
                          alignment: Alignment.bottomRight,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              item.playable
                                  ? Icons.play_circle_fill_rounded
                                  : Icons.arrow_circle_right_rounded,
                              size: 38,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (item.playbackPositionTicks > 0 &&
                      item.runTimeTicks != null &&
                      item.runTimeTicks! > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: (item.playbackPositionTicks / item.runTimeTicks!)
                            .clamp(0.0, 1.0),
                        minHeight: 4,
                        backgroundColor: Colors.black54,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 9),
            Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: hovered ? _accent : Colors.white,
              ),
            ),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            if (item.fileName case final fileName? when item.playable)
              Tooltip(
                message: fileName,
                child: Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
          ],
        ),
      );
}

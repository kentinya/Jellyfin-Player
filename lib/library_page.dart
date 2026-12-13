import 'dart:async';
import 'dart:io' show Platform;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_palette.dart';
import 'jellyfin_api.dart';
import 'music_library_view.dart';
import 'playback_preferences.dart';
import 'quick_connect_dialog.dart';
import 'session_store.dart';
import 'screen_library_view.dart';
import 'video_playback_route.dart';

typedef LibraryRoute = Widget Function(JellyfinApi api, JellyfinItem item);
typedef LibraryMusicAction = void Function(
    JellyfinApi api, JellyfinItem track, List<JellyfinItem> queue);

const _bg = CinemaPalette.background;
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
  bool rememberLogin = true;
  bool restoring = true;
  final server = TextEditingController(text: 'http://localhost:8096');
  final username = TextEditingController();
  final password = TextEditingController();
  final search = TextEditingController();
  final searchFocus = FocusNode();
  List<JellyfinItem>? library;
  List<JellyfinItem> resumeItems = [];
  List<JellyfinItem> nextUpItems = [];
  String? dashboardWarning;
  String? error;
  bool busy = false;
  int tab = 0;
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
    unawaited(_restoreLogin());
  }

  Future<void> _restoreLogin() async {
    try {
      final saved = await sessions.load();
      if (saved == null) return;
      api.restoreSession(
          serverUrl: saved.serverUrl,
          savedToken: saved.token,
          savedUserId: saved.userId,
          savedUsername: saved.username);
      server.text = saved.serverUrl;
      username.text = saved.username;
      final items = await api.fetchItems(
          limit: 1); // Reject stale tokens before opening UI.
      if (mounted) setState(() => library = items);
      await _loadDashboard();
    } on JellyfinApiException catch (e) {
      // A transient network outage is not evidence of an invalid token.
      if (e.isAuthenticationFailure) {
        await sessions.clear();
        api.logout();
      } else if (mounted) {
        setState(() {
          error = '自动登录暂不可用：$e';
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = '恢复会话失败：$e');
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  Future<void> signOut() async {
    try {
      await sessions.clear();
    } catch (e) {
      if (mounted) setState(() => error = '清除登录信息失败：$e');
      return;
    }
    _clearSearch();
    await widget.stopMusic();
    api.logout();
    if (mounted) {
      setState(() {
        library = null;
        resumeItems = [];
        nextUpItems = [];
        tab = 0;
        search.clear();
        password.clear();
        error = null;
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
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
    if (busy) return;
    final shouldRemember = rememberLogin;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      api.setServer(server.text);
      if (!await authenticate() || !mounted) return;
      final items = await api.fetchItems(limit: 1);
      if (!mounted) return;
      username.text = api.username ?? '';
      password.clear();
      try {
        if (shouldRemember) {
          await sessions.save(SavedSession(
              serverUrl: api.baseUrl,
              userId: api.userId!,
              username: api.username ?? '',
              token: api.token!));
        } else {
          await sessions.clear();
        }
      } catch (storageError) {
        if (mounted) setState(() => error = '登录成功，但保存偏好失败：$storageError');
      }
      if (!mounted) return;
      setState(() => library = items);
      await _loadDashboard();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    if (tab == 3 && search.text.trim().isEmpty) {
      setState(() => _musicRevision++);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final items = await api.fetchItems(limit: 1);
      if (mounted) setState(() => library = items);
      await _loadDashboard();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          _videoLibraryRevision++;
        });
      }
    }
  }

  Future<void> _loadDashboard() async {
    try {
      final results = await Future.wait([api.fetchResume(), api.fetchNextUp()]);
      if (mounted) {
        setState(() {
          resumeItems = results[0];
          nextUpItems = results[1];
          dashboardWarning = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => dashboardWarning = '部分首页推荐加载失败：$e');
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
    setState(() {});
    if (value.trim().isEmpty) return;
    final version = _searchVersion;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_fetchSearchPage(version: version, reset: true));
    });
  }

  Future<void> _fetchSearchPage(
      {required int version, required bool reset}) async {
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
      final page = await api.searchItems(term,
          startIndex: offset,
          types: switch (tab) {
            1 => 'Movie',
            2 => 'Series',
            3 => 'MusicAlbum,Audio',
            _ => 'Movie,Series,MusicAlbum,Audio',
          });
      if (!mounted || version != _searchVersion) return;
      setState(() {
        if (reset) {
          searchResults = page.items;
        } else {
          final ids = searchResults.map((i) => i.id).toSet();
          searchResults = [
            ...searchResults,
            ...page.items.where((i) => ids.add(i.id))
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
          item, songs.any((entry) => entry.id == item.id) ? songs : [item]);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => item.type == 'MusicAlbum'
            ? MusicAlbumPage(api: api, album: item, onPlay: _playMusic)
            : widget.openMediaDetails(api, item)));
    if (mounted && tab != 3) await refresh();
  }

  @override
  Widget build(BuildContext context) => restoring
      ? const Scaffold(body: Center(child: CircularProgressIndicator()))
      : library == null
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
                  Text('JELLYFIN CINEMA',
                      textAlign: TextAlign.center,
                      style: Theme.of(context)
                          .textTheme
                          .headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  const Text('你的私人影视与音乐中心',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white60)),
                  const SizedBox(height: 35),
                  TextField(
                      controller: server,
                      enabled: !busy,
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.dns_outlined),
                          labelText: '服务器地址')),
                  const SizedBox(height: 13),
                  TextField(
                      controller: username,
                      enabled: !busy,
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.person_outline),
                          labelText: '用户名')),
                  const SizedBox(height: 13),
                  TextField(
                      controller: password,
                      enabled: !busy,
                      obscureText: true,
                      onSubmitted: (_) {
                        if (!busy) connect();
                      },
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.lock_outline),
                          labelText: '密码')),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('记住登录状态（Windows 安全存储）'),
                    value: rememberLogin,
                    onChanged: busy
                        ? null
                        : (value) =>
                            setState(() => rememberLogin = value ?? false),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                      onPressed: busy ? null : connect,
                      icon: const Icon(Icons.login_rounded),
                      label: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(busy ? '正在连接…' : '连接 Jellyfin'))),
                  const SizedBox(height: 9),
                  OutlinedButton.icon(
                    onPressed: busy ? null : quickConnect,
                    icon: const Icon(Icons.phonelink_lock_rounded),
                    label: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Text('快速连接'),
                    ),
                  ),
                  if (error != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(error!,
                            style: const TextStyle(color: Colors.redAccent))),
                  const SizedBox(height: 16),
                  const Text('密码不会保存；勾选后仅访问令牌写入系统保护的安全存储。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.white38)),
                ],
              )),
        ))),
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
              body: LayoutBuilder(builder: (context, size) {
                final compact = size.maxWidth < 980;
                return Row(children: [
                  SizedBox(
                      width: compact ? 76 : 216,
                      child: Container(
                          decoration: const BoxDecoration(
                              color: _bg,
                              border: Border(right: BorderSide(color: _line))),
                          padding: const EdgeInsets.fromLTRB(12, 22, 12, 16),
                          child: Material(
                              type: MaterialType.transparency,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (!compact)
                                    const Padding(
                                        padding: EdgeInsets.only(
                                            left: 12, bottom: 26),
                                        child: Row(children: [
                                          Icon(
                                              Icons.play_circle_outline_rounded,
                                              color: _accent,
                                              size: 23),
                                          SizedBox(width: 9),
                                          Text('CINEMA',
                                              style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: 2,
                                                  fontSize: 16)),
                                        ])),
                                  _nav(0, Icons.home_rounded, '首页',
                                      compact: compact),
                                  _nav(1, Icons.movie_outlined, '电影',
                                      compact: compact),
                                  _nav(2, Icons.tv_outlined, '电视剧',
                                      compact: compact),
                                  _nav(3, Icons.album_outlined, '音乐',
                                      compact: compact),
                                  const Spacer(),
                                  PopupMenuButton<VideoPlaybackMode>(
                                    tooltip: '播放策略：${PlaybackPreferences.videoMode.label}',
                                    initialValue: PlaybackPreferences.videoMode,
                                    icon: compact
                                        ? const Icon(Icons.tune_rounded)
                                        : null,
                                    child: compact ? null : ListTile(
                                      dense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                                      title: Text(PlaybackPreferences.videoMode.label,
                                          style: const TextStyle(fontSize: 13)),
                                      subtitle: const Text('播放策略',
                                          style: TextStyle(fontSize: 10)),
                                      trailing: const Icon(Icons.expand_more_rounded),
                                    ),
                                    onSelected: (mode) => setState(() =>
                                        PlaybackPreferences.videoMode = mode),
                                    itemBuilder: (_) => [
                                      for (final mode in VideoPlaybackMode.values)
                                        PopupMenuItem(
                                          value: mode,
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            title: Text(mode.label),
                                            subtitle: Text(mode.description),
                                          ),
                                        ),
                                    ],
                                  ),
                                  if (Platform.isWindows)
                                    PopupMenuButton<VideoAudioMenuAction>(
                                      tooltip: '视频音频输出模式',
                                      icon: compact ? const Icon(Icons.speaker_outlined) : null,
                                      child: compact ? null : ListTile(
                                        dense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                                        title: const Text('视频音频输出', style: TextStyle(fontSize: 13)),
                                        subtitle: Text(PlaybackPreferences.videoHdmiPassthrough
                                            ? 'HDMI 直通已启用'
                                            : PlaybackPreferences.videoAudioAccess.label,
                                            style: const TextStyle(fontSize: 10)),
                                        trailing: const Icon(Icons.expand_more_rounded),
                                      ),
                                      onSelected: (option) => setState(() {
                                        switch (option) {
                                          case VideoAudioMenuAction.shared:
                                            PlaybackPreferences.videoAudioAccess = VideoAudioAccess.shared;
                                          case VideoAudioMenuAction.exclusive:
                                            PlaybackPreferences.videoAudioAccess = VideoAudioAccess.exclusive;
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
                                              subtitle: Text(mode == VideoAudioAccess.exclusive
                                                  ? 'PCM 独占请求；下一次打开视频生效'
                                                  : 'PCM 共享模式；不切换直通开关'),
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
                                    PopupMenuButton<bool>(
                                      tooltip: '视频缓存',
                                      icon: compact
                                          ? const Icon(Icons.storage_rounded)
                                          : null,
                                      child: compact ? null : ListTile(
                                        dense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                                        title: const Text('视频缓存', style: TextStyle(fontSize: 13)),
                                        subtitle: Text(PlaybackPreferences.highBitrateVideoCache
                                            ? '高码率缓存' : '默认缓存',
                                            style: const TextStyle(fontSize: 10)),
                                        trailing: const Icon(Icons.expand_more_rounded),
                                      ),
                                      onSelected: (high) => setState(() =>
                                          PlaybackPreferences.highBitrateVideoCache = high),
                                      itemBuilder: (_) => [
                                        CheckedPopupMenuItem(
                                          value: false,
                                          checked: !PlaybackPreferences.highBitrateVideoCache,
                                          child: const Text('默认缓存'),
                                        ),
                                        CheckedPopupMenuItem(
                                          value: true,
                                          checked: PlaybackPreferences.highBitrateVideoCache,
                                          child: const ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            title: Text('高码率缓存'),
                                            subtitle: Text('预读上限 192 MiB，下一次打开视频生效'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  if (!compact)
                                    SwitchListTile(
                                      dense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 8),
                                      title: const Text('硬件解码',
                                          style: TextStyle(fontSize: 13)),
                                      subtitle: const Text('切换后对新播放生效',
                                          style: TextStyle(fontSize: 10)),
                                      value: PlaybackPreferences
                                          .hardwareAcceleration,
                                      onChanged: (v) => setState(() =>
                                          PlaybackPreferences
                                              .hardwareAcceleration = v),
                                    ),
                                  if (!compact)
                                    Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        child: Text(
                                            api.serverName ?? 'Jellyfin',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                color: Colors.white54))),
                                  const SizedBox(height: 8),
                                  if (compact)
                                    IconButton(
                                        tooltip: '退出登录',
                                        onPressed: signOut,
                                        icon: const Icon(Icons.logout))
                                  else
                                    TextButton.icon(
                                        onPressed: signOut,
                                        icon: const Icon(Icons.logout),
                                        label: const Text('退出登录')),
                                ],
                              )))),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                        Padding(
                            padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
                            child: Row(children: [
                              Expanded(
                                  child: Text(
                                      term.isNotEmpty
                                          ? '搜索结果'
                                          : ['首页', '电影', '电视剧', '音乐'][tab],
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineMedium
                                          ?.copyWith(
                                              fontWeight: FontWeight.bold))),
                              SizedBox(
                                  width: compact ? 160 : 280,
                                  child: TextField(
                                      controller: search,
                                      focusNode: searchFocus,
                                      onChanged: _searchChanged,
                                      decoration: const InputDecoration(
                                          prefixIcon: Icon(Icons.search),
                                          hintText: '搜索影视与音乐',
                                          isDense: true))),
                              const SizedBox(width: 8),
                              IconButton(
                                  tooltip: '刷新媒体库',
                                  onPressed: busy ? null : refresh,
                                  icon: const Icon(Icons.refresh)),
                            ])),
                        if (busy) const LinearProgressIndicator(minHeight: 2),
                        if (error != null)
                          Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 28),
                              child: Row(children: [
                                const Icon(Icons.wifi_off_rounded,
                                    size: 18, color: Colors.orangeAccent),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(error!,
                                        style: const TextStyle(
                                            color: Colors.orangeAccent))),
                                TextButton.icon(
                                    onPressed: busy ? null : refresh,
                                    icon: const Icon(Icons.refresh),
                                    label: const Text('重试连接')),
                              ])),
                        if (searching)
                          const LinearProgressIndicator(minHeight: 2),
                        if (searchError != null)
                          Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 28),
                              child: Row(children: [
                                Expanded(
                                    child: Text(searchError!,
                                        style: const TextStyle(
                                            color: Colors.orangeAccent))),
                                TextButton(
                                    onPressed: () => _fetchSearchPage(
                                        version: _searchVersion, reset: true),
                                    child: const Text('重试'))
                              ])),
                        if (tab == 3 && term.isEmpty)
                          Expanded(
                              child: MusicLibraryView(
                                  key: ValueKey(_musicRevision),
                                  api: api,
                                  onOpen: openItem,
                                  onPlay: _playMusic))
                        else if (term.isEmpty)
                          Expanded(
                              child: ScreenLibraryView(
                            tab: tab,
                            api: api,
                            refreshRevision: _videoLibraryRevision,
                            resume: resumeItems,
                            upNext: nextUpItems,
                            warning: dashboardWarning,
                            onOpen: openItem,
                            onPlay: _playFromWatchShelf,
                            onNavigate: _selectTab,
                          ))
                        else
                          Expanded(
                              child: ListView(children: [
                            if (filtered.isNotEmpty)
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(28, 22, 28, 0),
                                child: Text('匹配媒体 · ${filtered.length} 项',
                                    style:
                                        Theme.of(context).textTheme.titleLarge),
                              ),
                            if (filtered.isEmpty &&
                                !searching &&
                                searchError == null)
                              Padding(
                                  padding: const EdgeInsets.all(32),
                                  child: Center(child: Text('服务器上没有匹配的媒体')))
                            else if (tab == 3) ...[
                              for (final item in filtered)
                                Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 28),
                                    child: MusicTrackRow(
                                        api: api,
                                        item: item,
                                        onTap: () => openItem(item))),
                            ] else
                              Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(28, 16, 28, 28),
                                  child: LayoutBuilder(
                                      builder: (context, constraints) {
                                    final columns = (constraints.maxWidth / 168)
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
                                              crossAxisSpacing: 18),
                                      itemCount: filtered.length,
                                      itemBuilder: (_, index) => _MediaTile(
                                          api: api,
                                          item: filtered[index],
                                          onTap: () =>
                                              openItem(filtered[index])),
                                    );
                                  })),
                            if (term.isNotEmpty && filtered.isNotEmpty)
                              Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(28, 0, 28, 28),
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
                                                      reset: false),
                                              icon:
                                                  const Icon(Icons.expand_more),
                                              label: Text(searchTotal == null
                                                  ? '加载更多结果'
                                                  : '已显示 ${filtered.length} / $searchTotal · 加载更多')))),
                          ])),
                      ])),
                ]);
              }),
            )));
  }

  Future<void> _playFromWatchShelf(JellyfinItem item) async {
    if (!item.playable || item.isAudio) return;
    await Navigator.of(context).push(VideoPlaybackRoute(
      builder: (_) => widget.openVideo(api, item),
    ));
    if (mounted) await refresh();
  }

  void _selectTab(int index) {
    _clearSearch();
    setState(() {
      tab = index;
      search.clear();
    });
  }

  Widget _nav(int index, IconData icon, String name, {bool compact = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Tooltip(
          message: name,
          child: ListTile(
            selected: tab == index,
            selectedTileColor: _accent.withValues(alpha: .14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            leading: Icon(icon, color: tab == index ? _accent : Colors.white60),
            title: compact
                ? null
                : Text(name,
                    style: TextStyle(
                        color: tab == index ? Colors.white : Colors.white70)),
            onTap: () => _selectTab(index),
          ),
        ),
      );
}

class _MediaTile extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  final VoidCallback onTap;
  const _MediaTile(
      {required this.api, required this.item, required this.onTap});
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
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Stack(fit: StackFit.expand, children: [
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
                          color: Colors.white24)),
                )),
            if (hovered)
              Positioned.fill(
                  child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: _accent, width: 2),
                  borderRadius: BorderRadius.circular(12),
                  gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Color(0xA6000000)]),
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
                            color: Colors.white))),
              )),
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
                      backgroundColor: Colors.black54)),
          ])),
          const SizedBox(height: 9),
          Text(item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: hovered ? _accent : Colors.white)),
          Text(item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ]),
      );
}

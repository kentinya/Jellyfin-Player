import 'music_library_view.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'audio_session.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_hdr/media_kit_hdr.dart';
import 'close_coordinator.dart';
import 'jellyfin_api.dart';
import 'session_store.dart';
import 'queue_controller.dart';
import 'app_version.dart';
import 'track_labels.dart';
import 'fullscreen_controller.dart';
import 'episode_browser.dart';
import 'playback_info.dart';
import 'playback_controls.dart';
import 'playback_reporter.dart';
import 'video_playback_session.dart';

const _bg = Color(0xFF101115);
const _panel = Color(0xFF191B21);
const _accent = Color(0xFFA9A0FF);
const _line = Color(0xFF292C34);
const _muted = Color(0xFFA0A3AD);

// Session-only setting until preferences storage is introduced.
class PlaybackPreferences {
  static bool hardwareAcceleration = true;
  static bool multichannelAudio = true;
}


Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.setMinimumSize(const Size(860, 560));
  await windowManager.setAsFrameless();
  await windowManager.setTitle('Jellyfin Cinema');
  await windowManager.setPreventClose(true);
  runApp(const JellyfinCinemaApp());
}

final audioSession = AudioSession();
Future<void> Function()? _flushVideoProgress;
final _nativeVideoVisible = ValueNotifier<bool>(false);
bool _appClosing = false;

class JellyfinCinemaApp extends StatelessWidget {
  const JellyfinCinemaApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Jellyfin Cinema', debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true, scaffoldBackgroundColor: _bg,
      colorScheme: ColorScheme.fromSeed(seedColor: _accent, brightness: Brightness.dark,
          surface: _panel),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: _panel,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _line)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _line)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _accent)),
      ),
    ),
    builder: (context, child) => DesktopShell(child: child ?? const SizedBox.shrink()),
    home: const CinemaHome(),
  );
}

/// One continuous application frame shared by all routes.
class DesktopShell extends StatefulWidget {
  final Widget child;
  const DesktopShell({super.key, required this.child});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> with WindowListener {
  bool get fullscreen => cinemaFullscreen.value;
  bool closing = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    cinemaFullscreen.addListener(_fullscreenChanged);
    _nativeVideoVisible.addListener(_fullscreenChanged);
    unawaited(_syncWindow());
  }

  Future<void> _syncWindow() async {
    try { await cinemaFullscreen.syncNative(); }
    catch (e) { debugPrint('Window state sync failed: $e'); }
  }

  Future<void> _syncFocus(bool focused) async {
    try { await cinemaFullscreen.setForeground(focused); }
    catch (e) { debugPrint('Window focus sync failed: $e'); }
  }

  void _fullscreenChanged() { if (mounted) setState(() {}); }

  Future<void> _close() async {
    if (closing) return;
    closing = true;
    _appClosing = true;
    final flushVideo = _flushVideoProgress;
    await closeCinemaWindow(
      hide: windowManager.hide, destroy: windowManager.destroy,
      flush: [
        if (flushVideo != null) flushVideo,
        if (audioSession.current != null) () async {
          unawaited(audioSession.player.pause().catchError((Object _) {}));
          await audioSession.stop();
        },
      ],
    );
  }

  @override
  void onWindowClose() => unawaited(_close());

  @override
  void onWindowBlur() => unawaited(_syncFocus(false));

  @override
  void onWindowFocus() => unawaited(_syncFocus(true));

  @override
  void dispose() {
    windowManager.removeListener(this);
    cinemaFullscreen.removeListener(_fullscreenChanged);
    _nativeVideoVisible.removeListener(_fullscreenChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    type: _nativeVideoVisible.value ? MaterialType.transparency : MaterialType.canvas,
    color: _nativeVideoVisible.value ? Colors.transparent : _bg,
    child: Column(children: [
      if (!fullscreen) SizedBox(
        height: 40,
        child: DecoratedBox(
          decoration: const BoxDecoration(color: _bg,
            border: Border(bottom: BorderSide(color: _line))),
          child: WindowCaption(
            backgroundColor: _bg,
            brightness: Brightness.dark,
            title: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.play_circle_outline_rounded, color: _accent, size: 18),
              SizedBox(width: 9),
              Text('Jellyfin Cinema · $appVersion',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _muted)),
            ]),
          ),
        ),
      ),
      Expanded(child: widget.child),
      if (!fullscreen) AnimatedBuilder(animation: audioSession, builder: (context, _) =>
        audioSession.current == null ? const SizedBox.shrink() : const MiniPlayer()),
    ]),
  );
}

class CinemaHome extends StatefulWidget {
  const CinemaHome({super.key, this.api, this.sessionStore = const SecureSessionStore()});
  final JellyfinApi? api;
  final SessionStore sessionStore;
  @override
  State<CinemaHome> createState() => _CinemaHomeState();
}

class _CinemaHomeState extends State<CinemaHome> {
  late final api = widget.api ?? JellyfinApi();
  SessionStore get sessions => widget.sessionStore;
  int _musicRevision = 0;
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
  bool connectionProblem = false;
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
      api.restoreSession(serverUrl: saved.serverUrl, savedToken: saved.token,
        savedUserId: saved.userId, savedUsername: saved.username);
      server.text = saved.serverUrl;
      username.text = saved.username;
      final items = await api.fetchItems(); // Reject stale tokens before opening UI.
      if (mounted) setState(() { library = items; connectionProblem = false; });
      await _loadDashboard();
    } on JellyfinApiException catch (e) {
      // A transient network outage is not evidence of an invalid token.
      if (e.isAuthenticationFailure) {
        await sessions.clear();
        api.logout();
      } else if (mounted) {
        setState(() { error = '自动登录暂不可用：$e'; connectionProblem = true; });
      }
    } catch (e) {
      if (mounted) setState(() => error = '恢复会话失败：$e');
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  Future<void> signOut() async {
    try { await sessions.clear(); } catch (e) {
      if (mounted) setState(() => error = '清除登录信息失败：$e');
      return;
    }
    _clearSearch();
    await audioSession.stop();
    api.logout();
    if (mounted) {
      setState(() {
        library = null; resumeItems = []; nextUpItems = [];
        tab = 0; search.clear(); password.clear(); error = null;
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    api.dispose(); server.dispose(); username.dispose(); password.dispose(); search.dispose(); searchFocus.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    setState(() { busy = true; error = null; });
    try {
      api.setServer(server.text);
      await api.login(username.text.trim(), password.text);
      final items = await api.fetchItems();
      try {
        if (rememberLogin) {
          await sessions.save(SavedSession(serverUrl: api.baseUrl,
            userId: api.userId!, username: username.text.trim(), token: api.token!));
        } else {
          await sessions.clear();
        }
      } catch (storageError) {
        if (mounted) setState(() => error = '登录成功，但保存偏好失败：$storageError');
      }
      if (mounted) setState(() { library = items; connectionProblem = false; });
      await _loadDashboard();
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); connectionProblem = true; });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    if (tab == 3 && search.text.trim().isEmpty) {
      setState(() => _musicRevision++);
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      final items = await api.fetchItems();
      if (mounted) setState(() { library = items; connectionProblem = false; });
      await _loadDashboard();
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); connectionProblem = true; });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _loadDashboard() async {
    try {
      final results = await Future.wait([api.fetchResume(), api.fetchNextUp()]);
      if (mounted) {
        setState(() {
          resumeItems = results[0]; nextUpItems = results[1]; dashboardWarning = null;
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

  Future<void> _fetchSearchPage({required int version, required bool reset}) async {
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
      final page = await api.searchItems(term, startIndex: offset,
        types: switch (tab) {
          1 => 'Movie', 2 => 'Series', 3 => 'MusicAlbum,Audio',
          _ => 'Movie,Series,MusicAlbum,Audio',
        });
      if (!mounted || version != _searchVersion) return;
      setState(() {
        if (reset) {
          searchResults = page.items;
        } else {
          final ids = searchResults.map((i) => i.id).toSet();
          searchResults = [...searchResults, ...page.items.where((i) => ids.add(i.id))];
        }
        searchTotal = page.total ?? (page.items.length < 48 ? searchResults.length : null);
      });
    } catch (e) {
      if (mounted && version == _searchVersion) setState(() => searchError = '服务器搜索失败：$e');
    } finally {
      if (mounted && version == _searchVersion) {
        setState(() {
          searching = false;
          searchMoreBusy = false;
        });
      }
    }
  }

  Future<void> openItem(JellyfinItem item) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
        DetailPage(api: api, item: item)));
    if (mounted && tab != 3) await refresh();
  }

  @override
  Widget build(BuildContext context) => restoring
      ? const Scaffold(body: Center(child: CircularProgressIndicator()))
      : library == null ? _loginPage() : _libraryPage();

  Widget _loginPage() => Scaffold(
    body: Center(child: SingleChildScrollView(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 450),
      child: Padding(padding: const EdgeInsets.all(28), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.live_tv_rounded, color: _accent, size: 70),
          const SizedBox(height: 20),
          Text('JELLYFIN CINEMA', textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          const Text('你的私人影视与音乐中心', textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60)),
          const SizedBox(height: 35),
          TextField(controller: server, decoration: const InputDecoration(
              prefixIcon: Icon(Icons.dns_outlined), labelText: '服务器地址')),
          const SizedBox(height: 13),
          TextField(controller: username, decoration: const InputDecoration(
              prefixIcon: Icon(Icons.person_outline), labelText: '用户名')),
          const SizedBox(height: 13),
          TextField(controller: password, obscureText: true, onSubmitted: (_) { if (!busy) connect(); },
              decoration: const InputDecoration(prefixIcon: Icon(Icons.lock_outline), labelText: '密码')),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('记住登录状态（Windows 安全存储）'),
            value: rememberLogin,
            onChanged: (value) => setState(() => rememberLogin = value ?? false),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: busy ? null : connect,
              icon: const Icon(Icons.login_rounded), label: Padding(
                padding: const EdgeInsets.all(12), child: Text(busy ? '正在连接…' : '连接 Jellyfin'))),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 16),
              child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
          const SizedBox(height: 16),
          const Text('密码不会保存；勾选后仅访问令牌写入系统保护的安全存储。',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.white38)),
        ],
      )),
    ))),
  );

  Widget _libraryPage() {
    final all = library!;
    final grouped = switch (tab) {
      1 => all.where((i) => i.type == 'Movie').toList(),
      2 => all.where((i) => i.type == 'Series').toList(),
      _ => all,
    };
    final term = search.text.trim().toLowerCase();
    final filtered = term.isEmpty ? grouped : searchResults;
    final candidates = all.where((item) => item.type == 'Movie' || item.type == 'Series');
    final featured = resumeItems.isNotEmpty ? resumeItems.first :
        candidates.isNotEmpty ? candidates.first : null;
    return CallbackShortcuts(bindings: {
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => searchFocus.requestFocus(),
      const SingleActivator(LogicalKeyboardKey.f5): () { unawaited(refresh()); },
    }, child: Focus(autofocus: true, child: Scaffold(body: LayoutBuilder(builder: (context, size) {
      final compact = size.maxWidth < 980;
      return Row(children: [
      SizedBox(width: compact ? 76 : 216, child: Container(
          decoration: const BoxDecoration(color: _bg,
            border: Border(right: BorderSide(color: _line))),
          padding: const EdgeInsets.fromLTRB(12, 22, 12, 16),
          child: Material(type: MaterialType.transparency, child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!compact) const Padding(padding: EdgeInsets.only(left: 12, bottom: 26), child: Row(children: [
                Icon(Icons.play_circle_outline_rounded, color: _accent, size: 23), SizedBox(width: 9),
                Text('CINEMA', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2, fontSize: 16)),
              ])),
              _nav(0, Icons.home_rounded, '首页', compact: compact),
              _nav(1, Icons.movie_outlined, '电影', compact: compact),
              _nav(2, Icons.tv_outlined, '电视剧', compact: compact),
              _nav(3, Icons.album_outlined, '音乐', compact: compact),
              const Spacer(),
              if (!compact) SwitchListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                title: const Text('硬件解码', style: TextStyle(fontSize: 13)),
                subtitle: const Text('切换后对新播放生效', style: TextStyle(fontSize: 10)),
                value: PlaybackPreferences.hardwareAcceleration,
                onChanged: (v) => setState(() => PlaybackPreferences.hardwareAcceleration = v),
              ),
              if (!compact) Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(api.serverName ?? 'Jellyfin', maxLines: 1,
                      overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54))),
              const SizedBox(height: 8),
              if (compact) IconButton(tooltip: '退出登录', onPressed: signOut, icon: const Icon(Icons.logout))
              else TextButton.icon(onPressed: signOut, icon: const Icon(Icons.logout), label: const Text('退出登录')),
            ],
          )))),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(28, 24, 28, 12), child: Row(children: [
          Expanded(child: Text(term.isNotEmpty ? '搜索结果' : ['发现', '电影', '电视剧', '音乐'][tab],
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold))),
          SizedBox(width: compact ? 160 : 280, child: TextField(controller: search, focusNode: searchFocus,
              onChanged: _searchChanged,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
                  hintText: '搜索影视与音乐', isDense: true))),
          const SizedBox(width: 8),
          IconButton(tooltip: '刷新媒体库', onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh)),
        ])),
        if (busy) const LinearProgressIndicator(minHeight: 2),
        if (error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Row(children: [
            const Icon(Icons.wifi_off_rounded, size: 18, color: Colors.orangeAccent),
            const SizedBox(width: 8),
            Expanded(child: Text(error!, style: const TextStyle(color: Colors.orangeAccent))),
            TextButton.icon(onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh), label: const Text('重试连接')),
          ])),
        if (searching) const LinearProgressIndicator(minHeight: 2),
        if (searchError != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Row(children: [Expanded(child: Text(searchError!, style: const TextStyle(color: Colors.orangeAccent))),
          TextButton(onPressed: () => _fetchSearchPage(version: _searchVersion, reset: true), child: const Text('重试'))])),
        if (tab == 3 && term.isEmpty)
          Expanded(child: MusicLibraryView(key: ValueKey(_musicRevision), api: api, onOpen: openItem))
        else Expanded(child: ListView(children: [
          if (tab == 0 && term.isEmpty) ...[
            if (dashboardWarning != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(dashboardWarning!, style: const TextStyle(color: Colors.amber))),
            if (featured != null) _featuredHero(featured, fromResume: resumeItems.isNotEmpty),
            if (resumeItems.isNotEmpty) _dashboardRow('继续观看', resumeItems),
            if (nextUpItems.isNotEmpty) _dashboardRow('接下来播放', nextUpItems),
          ],
          if (filtered.isNotEmpty) Padding(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
            child: Row(children: [
              Expanded(child: Text(term.isNotEmpty ? '匹配媒体' :
                tab == 0 ? '媒体库' : ['媒体库', '全部电影', '全部剧集', '全部专辑'][tab],
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
              Text('${filtered.length} 项', style: const TextStyle(color: _muted, fontSize: 12)),
            ]),
          ),
          if (filtered.isEmpty && !searching && searchError == null) Padding(padding: const EdgeInsets.all(32),
              child: Center(child: Text(term.isEmpty ? '暂无媒体，请刷新或切换分类' : '服务器上没有匹配的媒体')))
          else Padding(padding: const EdgeInsets.fromLTRB(28, 16, 28, 28), child: LayoutBuilder(builder: (context, constraints) {
            final columns = (constraints.maxWidth / 168).floor().clamp(1, 9);
            return GridView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns, childAspectRatio: .61,
                  mainAxisSpacing: 24, crossAxisSpacing: 18),
              itemCount: filtered.length,
              itemBuilder: (_, index) => MediaTile(api: api, item: filtered[index],
                  onTap: () => openItem(filtered[index])),
            );
          })),
          if (term.isNotEmpty && filtered.isNotEmpty) Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
            child: Center(child: searchMoreBusy
              ? const CircularProgressIndicator()
              : TextButton.icon(
                  onPressed: searchTotal != null && filtered.length >= searchTotal!
                    ? null : () => _fetchSearchPage(version: _searchVersion, reset: false),
                  icon: const Icon(Icons.expand_more),
                  label: Text(searchTotal == null ? '加载更多结果' :
                    '已显示 ${filtered.length} / $searchTotal · 加载更多')))),
        ])),
      ])),
    ]);
    }),)));
  }

  Widget _featuredHero(JellyfinItem item, {required bool fromResume}) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 10, 28, 20),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(height: 292, child: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: _panel),
        Positioned.fill(left: 110, child: Image.network(
          api.endpoint('Items/${item.id}/Images/Backdrop/0',
            {'maxWidth': '1280', 'quality': '85'}).toString(),
          headers: api.mediaHeaders, fit: BoxFit.cover, alignment: Alignment.centerRight,
          errorBuilder: (context, error, stackTrace) => Image.network(
            api.imageUrl(item.id, width: 850).toString(), headers: api.mediaHeaders,
            fit: BoxFit.cover, alignment: Alignment.topCenter,
            errorBuilder: (context, error, stackTrace) => const ColoredBox(color: _panel)),
        )),
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          colors: [Color(0xFF131419), Color(0xED131419), Color(0x66131419), Color(0x11131419)],
          stops: [0, .35, .7, 1])),
        ),
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.bottomCenter, end: Alignment.topCenter,
          colors: [Color(0x99101115), Colors.transparent]))),
        Positioned(left: 28, top: 25, right: 24, bottom: 25,
          child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(fromResume ? '继续观看' : '精选媒体',
                  style: const TextStyle(color: _accent, fontSize: 12,
                    fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                const SizedBox(height: 12),
                Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 32, height: 1.12, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Text(item.subtitle, style: const TextStyle(color: _muted, fontWeight: FontWeight.w500)),
                if (item.overview?.isNotEmpty == true) ...[
                  const SizedBox(height: 10),
                  Text(item.overview!, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, height: 1.5)),
                ],
                const SizedBox(height: 22),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white,
                    foregroundColor: _bg, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
                  onPressed: () async {
                    if (fromResume && item.playable && !item.isAudio) {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
                        PlaybackPage(api: api, item: item)));
                      if (mounted) await refresh();
                    } else {
                      await openItem(item);
                    }
                  },
                  icon: Icon(fromResume && item.playable && !item.isAudio
                    ? Icons.play_arrow_rounded : Icons.info_outline_rounded),
                  label: Text(fromResume && item.playable && !item.isAudio ? '继续观看' : '查看详情')),
              ],
            ),
          )),
        ),
      ])),
    ),
  );

  Widget _dashboardRow(String title, List<JellyfinItem> items) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 12, 28, 12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 14),
      SizedBox(height: 248, child: ListView.separated(scrollDirection: Axis.horizontal,
        itemCount: items.length, separatorBuilder: (context, index) => const SizedBox(width: 18),
        itemBuilder: (_, index) => SizedBox(width: 150,
          child: MediaTile(api: api, item: items[index], onTap: () => openItem(items[index])))),
      ),
    ]),
  );

  Widget _nav(int index, IconData icon, String name, {bool compact = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Tooltip(
      message: name,
      child: ListTile(selected: tab == index, selectedTileColor: _accent.withValues(alpha: .14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: Icon(icon, color: tab == index ? _accent : Colors.white60),
        title: compact ? null : Text(name, style: TextStyle(color: tab == index ? Colors.white : Colors.white70)),
        onTap: () { _clearSearch(); setState(() { tab = index; search.clear(); }); },
      ),
    ),
  );
}

class MediaTile extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  final VoidCallback onTap;
  const MediaTile({super.key, required this.api, required this.item, required this.onTap});
  @override
  State<MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<MediaTile> {
  bool hovered = false;
  JellyfinApi get api => widget.api;
  JellyfinItem get item => widget.item;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(10), onTap: widget.onTap,
    onHover: (value) => setState(() => hovered = value),
    mouseCursor: SystemMouseCursors.click,
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Stack(fit: StackFit.expand, children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(
          api.imageUrl(item.id).toString(), headers: api.mediaHeaders,
          fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => Container(
            color: _panel, child: Icon(item.type == 'MusicAlbum' ? Icons.album : Icons.movie,
                size: 54, color: Colors.white24)),
        )),
        if (hovered) Positioned.fill(child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: _accent, width: 2),
            borderRadius: BorderRadius.circular(12),
            gradient: const LinearGradient(begin: Alignment.topCenter,
              end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xA6000000)]),
          ),
          child: Align(alignment: Alignment.bottomRight, child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(item.playable ? Icons.play_circle_fill_rounded : Icons.arrow_circle_right_rounded,
              size: 38, color: Colors.white))),
        )),
        if (item.playbackPositionTicks > 0 && item.runTimeTicks != null && item.runTimeTicks! > 0)
          Positioned(left: 0, right: 0, bottom: 0, child: LinearProgressIndicator(
              value: (item.playbackPositionTicks / item.runTimeTicks!).clamp(0.0, 1.0),
              minHeight: 4, backgroundColor: Colors.black54)),
      ])),
      const SizedBox(height: 9),
      Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: FontWeight.w600, color: hovered ? _accent : Colors.white)),
      Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white54, fontSize: 12)),
    ]),
  );
}

class CollectionPage extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  const CollectionPage({super.key, required this.api, required this.item});
  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> {
  late Future<List<JellyfinItem>> future;
  @override
  void initState() { super.initState(); future = widget.api.children(widget.item); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.item.name), backgroundColor: _bg),
    body: widget.item.type == 'Season' ? EpisodeBrowser(api: widget.api,
      load: () => widget.api.children(widget.item), onSelect: (episode) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaybackPage(api: widget.api, item: episode)))) :
    FutureBuilder<List<JellyfinItem>>(future: future, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) return Center(child: Text('加载失败：${snapshot.error}'));
      final children = snapshot.data ?? [];
      if (children.isEmpty) return const Center(child: Text('这里暂时没有内容'));
      return ListView.builder(padding: const EdgeInsets.all(24), itemCount: children.length,
        itemBuilder: (context, index) {
          final item = children[index];
          return Card(color: _panel, child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            leading: Icon(item.type == 'Audio' ? Icons.music_note :
                item.playable ? Icons.play_circle_outline : Icons.folder_open, color: _accent),
            title: Text(item.name),
            subtitle: Text(item.subtitle, style: const TextStyle(color: Colors.white54)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => item.isAudio
                ? audioSession.start(widget.api, item, children)
                : Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
                    DetailPage(api: widget.api, item: item))),
          ));
        },
      );
    }),
  );
}

class DetailPage extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  const DetailPage({super.key, required this.api, required this.item});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  late Future<JellyfinItem> detail = widget.api.fetchDetail(widget.item.id);

  Future<void> _play(JellyfinItem item) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaybackPage(api: widget.api, item: item)));
    if (mounted) setState(() => detail = widget.api.fetchDetail(item.id));
  }

  Widget _mediaDetail(JellyfinItem item, bool offline) {
    final episode = item.type == 'Episode';
    final duration = item.runTimeTicks == null ? null : (item.runTimeTicks! / 600000000).round();
    final position = item.resumeAt;
    final progress = item.hasResume && (item.runTimeTicks ?? 0) > 0
      ? (item.playbackPositionTicks / item.runTimeTicks!).clamp(0.0, 1.0).toDouble() : null;
    final details = <String>[
      if (episode) item.subtitle,
      if (item.year != null) '${item.year}',
      if (duration != null) '$duration 分钟',
      if (item.communityRating != null && item.communityRating! > 0) '评分 ${item.communityRating!.toStringAsFixed(1)}',
    ];
    return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(height: 340, child: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: _panel),
        Image.network(widget.api.backdropUrl(item.seriesId ?? item.id).toString(),
          headers: widget.api.mediaHeaders, fit: BoxFit.cover,
          errorBuilder: (context, error, stack) => Image.network(widget.api.imageUrl(item.id, width: 960).toString(),
            headers: widget.api.mediaHeaders, fit: BoxFit.cover,
            errorBuilder: (context, error, stack) => const ColoredBox(color: _panel))),
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0x44101115), Color(0x80101115), _bg], stops: [0, .40, 1]))),
        Positioned(left: 32, right: 32, bottom: 24, child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(width: episode ? 236 : 140,
            height: episode ? 133 : 210, child: Image.network(widget.api.imageUrl(item.id, width: 600).toString(),
              headers: widget.api.mediaHeaders, fit: BoxFit.cover, errorBuilder: (context, error, stack) =>
                const ColoredBox(color: _panel, child: Icon(Icons.movie_outlined, size: 42))))),
          const SizedBox(width: 24),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (episode && item.seriesName?.isNotEmpty == true) Text(item.seriesName!,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _accent, fontWeight: FontWeight.w600, fontSize: 15)),
            const SizedBox(height: 6),
            Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.15)),
            const SizedBox(height: 12),
            Text(details.isEmpty ? item.subtitle : details.join('  ·  '), style: const TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 18),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _bg,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
                onPressed: () => _play(item), icon: const Icon(Icons.play_arrow_rounded),
                label: Text(item.hasResume ? '继续播放' : '播放', style: const TextStyle(fontWeight: FontWeight.w700))),
              if (episode && item.seriesId != null) OutlinedButton.icon(
                onPressed: () async {
                  try {
                    final series = await widget.api.fetchDetail(item.seriesId!);
                    if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetailPage(api: widget.api, item: series)));
                  } catch (_) {
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('暂时无法加载剧集列表')));
                  }
                }, icon: const Icon(Icons.video_library_outlined), label: const Text('查看全部剧集')),
            ]),
          ])),
        ])),
      ])),
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100), child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 6, 32, 32), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (progress != null) ...[
            Row(children: [const Icon(Icons.history_rounded, color: _accent, size: 18), const SizedBox(width: 8),
              Text('已观看 ${position.inHours > 0 ? '${position.inHours} 小时 ' : ''}${position.inMinutes.remainder(60)} 分钟', style: const TextStyle(color: _muted)),
              const Spacer(), Text('${(progress * 100).round()}%', style: const TextStyle(color: _muted))]),
            const SizedBox(height: 10), LinearProgressIndicator(value: progress, minHeight: 4, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 24),
          ] else if (item.played) const Padding(padding: EdgeInsets.only(bottom: 18), child: Text('已观看', style: TextStyle(color: _accent))),
          if (item.genres.isNotEmpty) Wrap(spacing: 8, runSpacing: 6, children: [for (final genre in item.genres)
            Chip(label: Text(genre), side: const BorderSide(color: _line), backgroundColor: _panel)]),
          const SizedBox(height: 20),
          const Text('剧情简介', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Text(item.overview?.trim().isNotEmpty == true ? item.overview! : '暂无剧情介绍',
            style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.75)),
          if (offline) const Padding(padding: EdgeInsets.only(top: 18), child: Text('详细信息暂不可用', style: TextStyle(color: _muted))),
        ])))),
    ]));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.item.name), backgroundColor: _bg),
    body: FutureBuilder<JellyfinItem>(future: detail, builder: (context, snapshot) {
      // An unavailable details endpoint must not prevent opening the item.
      final item = snapshot.data ?? widget.item;
      if (item.type == 'Series' || item.type == 'Season') {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(28, 20, 28, 12), child: Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 76, height: 108,
              child: Image.network(widget.api.imageUrl(item.id).toString(), headers: widget.api.mediaHeaders,
                fit: BoxFit.cover, errorBuilder: (context, error, stack) => const ColoredBox(color: _panel, child: Icon(Icons.tv))))),
            const SizedBox(width: 18),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.name, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(item.overview ?? item.subtitle, maxLines: 3, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _muted)),
            ])),
          ])),
          Expanded(child: EpisodeBrowser(api: widget.api,
            load: () => item.type == 'Series' ? widget.api.fetchSeriesEpisodes(item.id) : widget.api.children(item),
            onSelect: (episode) => Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
              PlaybackPage(api: widget.api, item: episode))))),
        ]);
      }
      if (item.type == 'Movie' || item.type == 'Episode') return _mediaDetail(item, snapshot.hasError);
      return SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(28),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 225, child: AspectRatio(aspectRatio: 2 / 3,
              child: Image.network(widget.api.imageUrl(item.id).toString(),
                headers: widget.api.mediaHeaders,
                fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => const ColoredBox(
                  color: _panel, child: Icon(Icons.movie, size: 72))))),
            const SizedBox(width: 30),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.name, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 10),
              Text(item.subtitle, style: const TextStyle(color: Colors.white60)),
              if (item.genres.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10),
                child: Text(item.genres.join(' · '))),
              const SizedBox(height: 18),
              Text(item.overview?.isNotEmpty == true ? item.overview! : '暂无剧情介绍'),
              const SizedBox(height: 24),
              if (item.playable) FilledButton.icon(
                onPressed: () => item.isAudio
                    ? audioSession.start(widget.api, item, [item])
                    : Navigator.push(context, MaterialPageRoute(builder: (_) =>
                        PlaybackPage(api: widget.api, item: item))),
                icon: const Icon(Icons.play_arrow),
                label: Text(item.hasResume ? '继续播放' : '立即播放')),
              if (!item.playable) FilledButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) =>
                  CollectionPage(api: widget.api, item: item))),
                icon: const Icon(Icons.view_list), label: Text(
                  item.type == 'MusicAlbum' ? '查看曲目' : '浏览内容')),
              if (snapshot.hasError) const Padding(padding: EdgeInsets.only(top: 12),
                child: Text('详细元数据暂不可用，显示媒体库中的资料',
                  style: TextStyle(color: Colors.amber))),
            ])),
          ],
        ))));
    }),
  );
}

class PlaybackPage extends StatefulWidget {
  final JellyfinApi api;
  final JellyfinItem item;
  final List<JellyfinItem> queue;
  const PlaybackPage({super.key, required this.api, required this.item,
      this.queue = const []});
  @override
  State<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends State<PlaybackPage> with WidgetsBindingObserver {
  late final Player player = Player(configuration: const PlayerConfiguration(libass: true));
  late final _session = VideoPlaybackSession(
    initialItem: widget.item,
    refresh: (item) => widget.api.refreshPlaybackItem(item),
    negotiate: (item) => widget.api.negotiateSources(item),
    readPosition: () => player.state.position,
  );
  JellyfinItem get activeItem => _session.item;
  PlaybackPlan? get plan => _session.plan;
  List<PlaybackPlan> get sources => _session.sources;
  bool get usingTranscode => _session.usingTranscode;
  Duration get playbackOffset => _session.offset;
  bool get stopReported => _session.closed;
  late final List<JellyfinItem> playQueue = widget.queue.isNotEmpty
      ? widget.queue : [widget.item];
  late final MusicQueueController musicQueue = MusicQueueController(
    length: playQueue.length,
    index: playQueue.indexWhere((i) => i.id == widget.item.id).clamp(0, playQueue.length - 1),
  );
  int get queueIndex => musicQueue.index;
  bool advancing = false;
  late final VideoController video = VideoController(player,
    configuration: VideoControllerConfiguration(
      hwdec: PlaybackPreferences.hardwareAcceleration ? 'auto-safe' : 'no',
      enableHardwareAcceleration: PlaybackPreferences.hardwareAcceleration,
    ));
  HdrVideoController? hdrController;
  bool nativeSurface = false;
  bool textureSurface = false;
  bool nativeUnavailable = false;
  bool rendererStarting = false;
  final subscriptions = <StreamSubscription<dynamic>>[];
  PlaybackReporter get _reporter => PlaybackReporter(widget.api);
  Timer? heartbeat;
  bool fallbackAttempted = false;
  bool softwareFallbackAttempted = false;
  bool dolbySoftwareFallbackAttempted = false;
  String? openingPlaybackError;
  bool sessionStarted = false;
  bool disposed = false;
  String? error;
  bool ready = false;
  String? syncError;
  bool controlsVisible = true;
  Timer? controlsTimer;
  Timer? feedbackTimer;
  final playerFocus = FocusNode(debugLabel: 'Playback');
  final controlHolds = <String>{};
  String? controlFeedback;
  Offset? lastPointer;
  Offset? hiddenAt;
  double lastVolume = 100;
  bool get canControl => ready && !opening && !advancing && !disposed && !stopReported;
  bool get showControls => controlsVisible || !ready || error != null;
  bool opening = false;

  bool _isHardwareDecodeError(Object error) {
    final message = error.toString().toLowerCase();
    return ['hwdec', 'hardware decoder', 'd3d11', 'dxva', 'nvdec', 'amf',
      'failed to create decoder', 'failed to initialize decoder'].any(message.contains);
  }

  Future<void> _setEngineProperty(String name, String value) async {
    try {
      await player.handle;
      final platform = player.platform;
      if (platform is NativePlayer) await platform.setProperty(name, value);
    } catch (_) {
      // Optional libmpv properties vary by bundled renderer/build.
    }
  }

  Future<void> _applySubtitleSafeArea() async {
    if (!mounted) return;
    final height = MediaQuery.sizeOf(context).height;
    final margin = showControls ? (height * .19).clamp(108.0, 190.0).round() : 48;
    await _setEngineProperty('sub-margin-y', '$margin');
  }

  Future<void> _configurePlaybackEngine() async {
    await _setEngineProperty('hwdec',
      PlaybackPreferences.hardwareAcceleration ? 'auto-safe' : 'no');
    // The native surface controller sets the hint per actual video transfer function.
    if (!nativeSurface) await _setEngineProperty('target-colorspace-hint', 'no');
    await _setEngineProperty('tone-mapping', 'auto');
    await _setEngineProperty('audio-channels',
      PlaybackPreferences.multichannelAudio ? 'auto' : 'stereo');
    await _setEngineProperty('sub-font-provider', 'auto');
    await _setEngineProperty('sub-font', 'Microsoft YaHei UI');
    await _setEngineProperty('sub-font-size', '42');
    await _setEngineProperty('sub-border-size', '3');
    await _setEngineProperty('sub-shadow-offset', '1');
    await _setEngineProperty('sub-use-margins', 'yes');
    await _applySubtitleSafeArea();
  }

  void _scheduleHide() {
    controlsTimer?.cancel();
    if (!mounted || disposed || !controlsVisible ||
        !canHideControls(playing: player.state.playing, ready: canControl,
          hasError: error != null, held: controlHolds.isNotEmpty)) {
      return;
    }
    controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !disposed && canHideControls(playing: player.state.playing,
          ready: canControl, hasError: error != null, held: controlHolds.isNotEmpty)) {
        _hideControls();
      }
    });
  }

  void _hideControls() {
    controlsTimer?.cancel();
    if (!mounted || disposed || !controlsVisible || !canControl || error != null) return;
    hiddenAt = lastPointer;
    controlHolds.remove('top');
    controlHolds.remove('bottom');
    setState(() => controlsVisible = false);
    unawaited(_applySubtitleSafeArea());
  }

  void _revealControls() {
    if (disposed || !mounted) return;
    hiddenAt = null;
    if (!controlsVisible) {
      setState(() => controlsVisible = true);
      unawaited(_applySubtitleSafeArea());
    }
    _scheduleHide();
  }

  void _pointerMoved(Offset position) {
    lastPointer = position;
    // Hiding the overlay can generate synthetic hover events at the old
    // position. Only actual pointer movement should wake it again.
    final origin = hiddenAt;
    if (!showControls && origin != null && (position - origin).distance < 8) return;
    _revealControls();
  }

  void _toggleControls() {
    if (!canControl || error != null || controlHolds.contains('panel')) return;
    if (controlsVisible) {
      _hideControls();
    } else {
      _revealControls();
    }
  }

  void _holdControls(String reason, bool held) {
    if (held) {
      controlHolds.add(reason);
      _revealControls();
    } else {
      controlHolds.remove(reason);
      _scheduleHide();
    }
  }

  Future<T?> _withPanel<T>(Future<T?> Function() open) async {
    if (!mounted || disposed || controlHolds.contains('panel')) return null;
    _holdControls('panel', true);
    try {
      return await open();
    } finally {
      if (mounted && !disposed) {
        _holdControls('panel', false);
        playerFocus.requestFocus();
        _revealControls();
      }
    }
  }

  void _showFeedback(String message) {
    if (!mounted || disposed) return;
    feedbackTimer?.cancel();
    setState(() => controlFeedback = message);
    feedbackTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted && !disposed) setState(() => controlFeedback = null);
    });
  }

  Future<void> _togglePlaying() async {
    if (!canControl) return;
    try {
      final wasPlaying = player.state.playing;
      await player.playOrPause();
      _showFeedback(wasPlaying ? '已暂停' : '继续播放');
    } catch (_) { _showFeedback('播放操作失败'); }
  }

  Future<void> _seekTo(Duration target) async {
    if (!canControl || player.state.duration <= Duration.zero) return;
    try {
      await player.seek(clampPlaybackPosition(target, player.state.duration));
    } catch (_) { _showFeedback('当前媒体无法跳转'); }
  }

  Future<void> _skip(int seconds) async {
    if (!canControl || player.state.duration <= Duration.zero) return;
    _revealControls();
    _showFeedback(seconds < 0 ? '快退 ${-seconds} 秒' : '快进 $seconds 秒');
    await _seekTo(player.state.position + Duration(seconds: seconds));
  }

  Future<void> _setVolume(double value, {bool notify = false}) async {
    if (!canControl) return;
    final target = value.clamp(0.0, 100.0).toDouble();
    if (target > 0) lastVolume = target;
    try {
      await player.setVolume(target);
      if (notify) _showFeedback(target == 0 ? '已静音' : '音量 ${target.round()}%');
    } catch (_) { _showFeedback('音量调整失败'); }
  }

  Future<void> _mute() async {
    final current = player.state.volume;
    if (current > 0) lastVolume = current;
    await _setVolume(current > 0 ? 0 : lastVolume, notify: true);
  }

  Future<void> _leaveFullscreen() async {
    try { await cinemaFullscreen.set(false); } catch (_) { /* A native window may already be closing. */ }
  }

  void _fullscreenChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_applySubtitleSafeArea());
    });
  }

  Future<void> _backFromPlayer() async {
    await _stopAndSave();
    // Detach while the Windows host still exists, before popping the route.
    final controller = hdrController;
    if (controller != null) {
      await controller.detach();
      hdrController = null;
      if (mounted) setState(() => nativeSurface = false);
      _nativeVideoVisible.value = false;
    }
    await _leaveFullscreen();
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<T?> _sidePanel<T>(Widget child, {double width = 490}) {
    _revealControls();
    return _withPanel(() => showDialog<T>(context: context, barrierColor: Colors.black45,
      builder: (ctx) => Dialog(alignment: Alignment.centerRight,
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: const Color(0xFF171920),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(width: width, height: MediaQuery.sizeOf(ctx).height * .86, child: child))));
  }

  Future<void> _showPlaybackInfo() async {
    if (!ready || opening || advancing) return;
    await _sidePanel<void>(PlaybackInfoPanel(player: player, plan: plan, transcoding: usingTranscode));
    if (mounted) _revealControls();
  }

  Future<void> _chooseEpisode() async {
    final current = activeItem;
    if (current.type != 'Episode' || current.seriesId == null || opening || advancing || !ready) return;
    final choice = await _sidePanel<JellyfinItem>(Builder(builder: (ctx) => Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 14, 12, 12), child: Row(children: [
        const Expanded(child: Text('选集', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        IconButton(tooltip: '关闭', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
      ])),
      Expanded(child: EpisodeBrowser(api: widget.api, current: current,
        load: () => widget.api.fetchSeriesEpisodes(current.seriesId!),
        onSelect: (episode) => Navigator.pop(ctx, episode))),
    ])), width: 530);
    if (choice == null || choice.id == activeItem.id || !mounted || opening || advancing) return;
    setState(() => advancing = true);
    try { await _switchTo(choice); }
    catch (e) { if (mounted) setState(() => error = '切换剧集失败：$e'); }
    finally { if (mounted) { setState(() => advancing = false); _revealControls(); } }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cinemaFullscreen.addListener(_fullscreenChanged);
    // Avoid simultaneous audio from the persistent mini-player and a video.
    unawaited(audioSession.stop());
    _flushVideoProgress = _stopAndSave;
    subscriptions.add(player.stream.playing.listen((_) => _revealControls()));
    subscriptions.add(player.stream.error.listen((message) {
      if (disposed || stopReported || _appClosing) return;
      if (opening || rendererStarting) {
        if (plan?.isDolbyVisionProfile81 == true) openingPlaybackError = message;
        return;
      }
      if (plan?.isDolbyVisionProfile81 == true && !usingTranscode && !dolbySoftwareFallbackAttempted) {
        _recoverPlayback(() async {
          if (usingTranscode || dolbySoftwareFallbackAttempted) return;
          await _retryDolbyWithSoftware(_reportPosition());
        });
      } else if (plan?.isDolbyVisionProfile81 != true &&
          _isHardwareDecodeError(message) && PlaybackPreferences.hardwareAcceleration && !softwareFallbackAttempted) {
        _recoverPlayback(() async {
          if (softwareFallbackAttempted || !PlaybackPreferences.hardwareAcceleration) return;
          softwareFallbackAttempted = true;
          PlaybackPreferences.hardwareAcceleration = false;
          await _setEngineProperty('hwdec', 'no');
          await _openPlan();
        });
      } else if (plan?.isDolbyVision == true && !usingTranscode && !fallbackAttempted) {
        final failedPlan = plan!;
        _recoverPlayback(() async {
          if (usingTranscode || fallbackAttempted) return;
          fallbackAttempted = true;
          opening = true;
          try {
            await _fallbackDolby(failedPlan, _reportPosition());
          } catch (_) {
            opening = false;
            rendererStarting = false;
            rethrow;
          }
        });
      } else if (plan?.canFallback == true && !usingTranscode && !fallbackAttempted) {
        _recoverPlayback(() async {
          if (usingTranscode || fallbackAttempted) return;
          fallbackAttempted = true;
          await _openPlan(forceTranscode: true);
        });
      } else if (mounted) {
        setState(() => error = message);
      }
    }));
    subscriptions.add(player.stream.completed.listen((completed) {
      if (completed && !disposed && !advancing) unawaited(_advance(completed: true));
    }));
    _start();
  }

  void _recoverPlayback(Future<void> Function() repair) {
    unawaited(_session.recover(() async {
      if (disposed || stopReported || _appClosing) return;
      await repair();
    }).catchError((Object failure) {
      if (mounted && !stopReported) setState(() => error = '$failure');
    }));
  }

  Future<bool> _prepareOutput() async {
    if (activeItem.isAudio) return true;
    if (nativeSurface) return true;
    if (textureSurface || nativeUnavailable) return false;
    final eligibility = await hdrSurfaceEligibility();
    if (disposed || stopReported || _appClosing) return false;
    if (!eligibility.eligible) {
      nativeUnavailable = true;
      if (mounted) setState(() => textureSurface = true);
      return false;
    }
    hdrController = HdrVideoController(player);
    setState(() => nativeSurface = true);
    _nativeVideoVisible.value = true;
    await WidgetsBinding.instance.endOfFrame;
    final result = await hdrController!.attach();
    if (disposed || stopReported || _appClosing) return false;
    if (result == HdrAttachResult.attached) {
      // Native attach sets its own defaults; restore the user's software decode choice.
      if (!PlaybackPreferences.hardwareAcceleration) await _setEngineProperty('hwdec', 'no');
      return true;
    }
    await _useTexture();
    return false;
  }

  Future<void> _useTexture() async {
    nativeUnavailable = true;
    final controller = hdrController;
    if (controller != null) await controller.detach();
    hdrController = null;
    if (disposed || stopReported || _appClosing) return;
    setState(() { nativeSurface = false; textureSurface = true; });
    _nativeVideoVisible.value = false;
    // Let the fallback Video initialize before opening its stream.
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _retryDolbyWithSoftware(Duration position) async {
    if (disposed || _appClosing || usingTranscode || dolbySoftwareFallbackAttempted) return;
    dolbySoftwareFallbackAttempted = true;
    opening = true;
    await _setEngineProperty('hwdec', 'no');
    if (disposed || _appClosing) return;
    await _openPlan(resumeOverride: position);
  }

  Future<bool> _waitForDecodedVideoParams() async {
    final native = player.platform;
    if (native is! NativePlayer) return false;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (disposed || stopReported || _appClosing || openingPlaybackError != null) return false;
      try {
        final values = await Future.wait([
          native.getProperty('video-params/w').timeout(const Duration(milliseconds: 500)),
          native.getProperty('video-params/h').timeout(const Duration(milliseconds: 500)),
        ]);
        final width = double.tryParse(values[0]) ?? 0;
        final height = double.tryParse(values[1]) ?? 0;
        if (width > 0 && height > 0) return true;
      } catch (_) { /* mpv may not publish video parameters until its first decoded frame. */ }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<void> _fallbackDolby(PlaybackPlan original, Duration position) async {
    final choices = await widget.api.negotiateSources(activeItem,
      forceVideoTranscode: true, startAt: position);
    if (disposed || stopReported || _appClosing) return;
    final matching = choices.where((p) => p.mediaSourceId == original.mediaSourceId).toList();
    if (matching.isEmpty || matching.first.transcodeUrl == null) {
      throw StateError('当前设备无法使用杜比视界渲染，服务器未提供兼容转码');
    }
    if (!_session.replacePlan(original, matching.first)) return;
    if (sessionStarted) {
      sessionStarted = false;
      await _reporter.stop(original, position: position);
    }
    if (disposed || stopReported || _appClosing) return;
    await _openPlan(forceTranscode: true, resumeOverride: position);
  }

  Future<void> _start() async {
    if (opening || disposed || stopReported || _appClosing) return;
    try {
      await _session.start(configure: _configurePlaybackEngine, open: _openPlan);
    } catch (e) {
      if (mounted && !stopReported) setState(() => error = '$e');
    }
  }

  Future<void> _advance({bool backwards = false, bool completed = false}) async {
    if (advancing || disposed || opening || stopReported) return;
    advancing = true;
    try {
      final current = activeItem;
      await _selectItem(() async {
        if (current.isAudio) {
          final next = backwards ? musicQueue.previous() : musicQueue.next(completed: completed);
          return next == null ? null : playQueue[next];
        }
        if (!backwards && current.type == 'Episode') {
          return widget.api.fetchNextEpisode(current);
        }
        return null;
      }, restart: completed && current.isAudio && musicQueue.repeat == RepeatMode.one);
    } catch (e) {
      if (mounted && !stopReported) setState(() => error = '切换下一项失败：$e');
    } finally {
      advancing = false;
    }
  }

  Future<void> _openPlan({bool forceTranscode = false, Duration? resumeOverride}) async {
    if (disposed || _appClosing) return;
    final attempt = _session.beginOpen(
      forceTranscode: forceTranscode, resumeOverride: resumeOverride);
    if (attempt == null) return;
    final selection = attempt.plan;
    final target = attempt.target;
    final seekTo = attempt.resume;
    opening = true;
    openingPlaybackError = null;
    if (mounted) setState(() { ready = false; error = null; });
    try {
      rendererStarting = true;
      final native = await _prepareOutput();
      if (disposed || stopReported || _appClosing) return;
      if (!native && !usingTranscode && selection.isDolbyVision) {
        fallbackAttempted = true;
        await _fallbackDolby(selection, seekTo);
        return;
      }
      // Let mpv apply its start position during opening, not an early seek
      // that can be discarded while the media is still loading.
      await player.open(Media(target.toString(), httpHeaders: widget.api.mediaHeaders,
        start: !usingTranscode && seekTo > Duration.zero ? seekTo : null));
      if (disposed || stopReported || _appClosing) return;
      if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
      if (nativeSurface && hdrController != null && !activeItem.isAudio) {
        // Wait until the demuxer has exposed a video track before probing the VO.
        if (!player.state.tracks.video.any((track) => isRealTrack(track.id))) {
          try { await player.stream.tracks.firstWhere((tracks) => tracks.video.any((track) => isRealTrack(track.id)))
            .timeout(const Duration(seconds: 8)); } on TimeoutException { /* Probe the actual output below. */ }
        }
        if (disposed || stopReported || _appClosing) return;
        final output = await hdrController!.awaitVideoOutput();
        if (disposed || stopReported || _appClosing) return;
        if (openingPlaybackError != null) throw StateError(openingPlaybackError!);
        if (output != HdrOutputStart.started) {
          await player.pause();
          await _useTexture();
          if (disposed || stopReported || _appClosing) return;
          if (selection.isDolbyVision && !usingTranscode) {
            fallbackAttempted = true;
            await _fallbackDolby(selection, seekTo);
          } else {
            await _openPlan(forceTranscode: forceTranscode, resumeOverride: seekTo);
          }
          return;
        }
      }
      rendererStarting = false;
      if (selection.isDolbyVisionProfile81 && !usingTranscode) {
        final decoded = await _waitForDecodedVideoParams();
        if (!decoded) throw StateError('Dolby Vision P8.1 未输出有效视频帧');
      }
      if (!usingTranscode && seekTo > Duration.zero && player.state.position < seekTo - const Duration(seconds: 2)) {
        try {
          await player.stream.duration.firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 3));
        } on TimeoutException { /* Some streams do not publish a duration. */ }
        if (disposed || stopReported) return;
        if (player.state.position < seekTo - const Duration(seconds: 2)) await player.seek(seekTo);
      }
      if (disposed || stopReported || _appClosing) return;
      _session.markOpened();
      if (!sessionStarted) {
        try {
          await _reporter.start(selection,
            position: seekTo > Duration.zero ? seekTo : player.state.position,
            playMethod: usingTranscode ? 'Transcode' : selection.playMethod);
          if (disposed || stopReported || _appClosing) return;
          sessionStarted = true;
        } catch (_) {
          // A server sync failure is not a decoder failure. Retry on the heartbeat.
          if (mounted) setState(() => syncError = '播放进度暂时无法同步到 Jellyfin');
        }
      }
      if (disposed || stopReported || _appClosing) return;
      heartbeat ??= PlaybackReporter.heartbeat(_reportProgress);
      opening = false;
      if (mounted) {
        setState(() => ready = true);
        _revealControls();
      }
    } catch (e) {
      rendererStarting = false;
      opening = false;
      if (disposed || stopReported || _appClosing) return;
      if (selection.isDolbyVisionProfile81 && !usingTranscode) {
        if (!dolbySoftwareFallbackAttempted) {
          await _retryDolbyWithSoftware(seekTo);
        } else if (!fallbackAttempted) {
          fallbackAttempted = true;
          try { await _fallbackDolby(selection, seekTo); } catch (fallbackError) {
            if (mounted) setState(() => error = '$fallbackError');
          }
        } else if (mounted) {
          setState(() => error = '$e');
        }
      } else if (_isHardwareDecodeError(e) && PlaybackPreferences.hardwareAcceleration && !softwareFallbackAttempted) {
        softwareFallbackAttempted = true;
        PlaybackPreferences.hardwareAcceleration = false;
        await _setEngineProperty('hwdec', 'no');
        await _openPlan(forceTranscode: forceTranscode);
      } else if (!usingTranscode && selection.isDolbyVision && !fallbackAttempted) {
        fallbackAttempted = true;
        try { await _fallbackDolby(selection, seekTo); } catch (fallbackError) {
          if (mounted) setState(() => error = '$fallbackError');
        }
      } else if (!usingTranscode && selection.canFallback && !fallbackAttempted) {
        fallbackAttempted = true;
        await _openPlan(forceTranscode: true);
      } else if (mounted) {
        setState(() => error = '$e');
      }
    }
  }

  Future<void> _reportProgress() async {
    final selection = plan;
    if (selection == null || opening || stopReported || _appClosing) return;
    try {
      if (!sessionStarted) {
        await _reporter.start(selection, position: _reportPosition(),
          paused: !player.state.playing, playMethod: usingTranscode ? 'Transcode' : selection.playMethod);
        if (disposed || stopReported || plan != selection) return;
        sessionStarted = true;
      }
      await _reporter.progress(selection,
        position: _reportPosition(), paused: !player.state.playing,
        playMethod: usingTranscode ? 'Transcode' : selection.playMethod);
      if (syncError != null && mounted) setState(() => syncError = null);
    } catch (_) {
      if (mounted && syncError == null) {
        setState(() => syncError = '播放进度暂时无法同步到 Jellyfin');
      }
    }
  }

  Duration _reportPosition() => _session.position();

  Future<void> _stopAndSave() => _session.close(() async {
    if (_appClosing) unawaited(player.pause().catchError((Object _) {}));
    heartbeat?.cancel();
    heartbeat = null;
    final selection = plan;
    if (selection != null && (sessionStarted || ready)) {
      sessionStarted = false;
      await _reporter.stop(selection, position: _reportPosition(),
        deadline: const Duration(seconds: 3));
    }
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      unawaited(_reportProgress());
    } else if (state == AppLifecycleState.resumed) {
      _revealControls();
    }
  }

  @override
  void dispose() {
    disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    cinemaFullscreen.removeListener(_fullscreenChanged);
    if (!_appClosing && (cinemaFullscreen.value || cinemaFullscreen.transitioning)) unawaited(_leaveFullscreen());
    _flushVideoProgress = null;
    controlsTimer?.cancel();
    feedbackTimer?.cancel();
    playerFocus.dispose();
    heartbeat?.cancel();
    unawaited(_stopAndSave());
    for (final subscription in subscriptions) { subscription.cancel(); }
    final controller = hdrController;
    if (nativeSurface) WidgetsBinding.instance.addPostFrameCallback((_) => _nativeVideoVisible.value = false);
    unawaited(() async {
      if (controller != null) await controller.detach();
      await player.dispose();
    }());
    super.dispose();
  }

  Future<void> _showQueue() async {
    final selected = await _withPanel(() => showModalBottomSheet<int>(context: context,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('当前专辑播放队列')),
        for (var i = 0; i < playQueue.length; i++)
          ListTile(selected: i == queueIndex,
            leading: Text('${i + 1}'), title: Text(playQueue[i].name),
            onTap: () => Navigator.pop(ctx, i)),
      ]))));
    if (selected == null || selected == queueIndex || !mounted) return;
    musicQueue.select(selected);
    // A direct track selection should use the same session-stop/start flow.
    await _switchTo(playQueue[selected]);
  }

  Future<void> _stopPrevious(PlaybackPlan previous, Duration position) async {
    if (!sessionStarted) return;
    sessionStarted = false;
    await _reporter.stop(previous, position: position);
  }

  Future<void> _selectItem(Future<JellyfinItem?> Function() resolve, {
    bool restart = false,
  }) => _session.switchItem(resolve, restart: restart,
    prepareEngine: () async {
      dolbySoftwareFallbackAttempted = false;
      openingPlaybackError = null;
      await _setEngineProperty('hwdec', PlaybackPreferences.hardwareAcceleration ? 'auto-safe' : 'no');
    },
    stopPrevious: _stopPrevious,
    didSelect: () {
      fallbackAttempted = false;
      softwareFallbackAttempted = false;
      if (mounted) setState(() { error = null; ready = false; });
    },
    open: _openPlan,
  );

  Future<void> _switchTo(JellyfinItem target, {bool restart = false}) =>
    _selectItem(() async => target, restart: restart);

  Future<void> _chooseSource() async {
    if (sources.length <= 1) return;
    final choice = await _withPanel(() => showModalBottomSheet<PlaybackPlan>(context: context,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('切换媒体源')),
        for (final option in sources) ListTile(
          selected: option.mediaSourceId == plan?.mediaSourceId,
          title: Text(option.displayName),
          subtitle: Text(option.transcodeFirst ? '服务器转码' : '支持直接播放'),
          onTap: () => Navigator.pop(ctx, option),
        ),
      ]))));
    if (choice == null || !mounted || choice.mediaSourceId == plan?.mediaSourceId) return;
    await _session.switchSource(choice,
      stopPrevious: _stopPrevious,
      didSelect: () => fallbackAttempted = false,
      open: _openPlan);
  }

  Future<void> _chooseAudioTrack() async {
    final available = player.state.tracks.audio.where((t) => isRealTrack(t.id)).toList();
    final selectedId = player.state.track.audio.id;
    await _sidePanel<void>(Builder(builder: (ctx) => _trackSheet(ctx, title: '音频', subtitle: '选择声音语言与声道',
        children: [
          _trackOption(ctx, title: '自动选择', detail: '由播放器选择默认音轨',
            icon: Icons.auto_awesome_rounded, selected: selectedId == 'auto',
            onTap: () async { await player.setAudioTrack(AudioTrack.auto()); if (ctx.mounted) Navigator.pop(ctx); }),
          if (available.isEmpty) _trackEmpty('当前媒体没有可切换的音轨'),
          for (var i = 0; i < available.length; i++)
            _audioTrackTile(ctx, available[i], i + 1, selectedId),
        ])));
  }

  Widget _audioTrackTile(BuildContext ctx, AudioTrack track, int number, String selectedId) {
    final metadata = usingTranscode ? null : plan?.matchTrack('Audio',
      title: track.title, language: track.language, codec: track.codec,
      channelCount: track.channelscount);
    final name = trackName(title: metadata?.displayTitle ?? track.title ?? metadata?.title,
      language: track.language ?? metadata?.language, fallback: '未标注语言');
    final details = [
      if ((track.codec ?? metadata?.codec)?.isNotEmpty == true)
        (track.codec ?? metadata!.codec!).toUpperCase(),
      if ((track.channels ?? metadata?.channels)?.isNotEmpty == true)
        (track.channels ?? metadata!.channels!),
      if ((track.channelscount ?? metadata?.channelCount) != null)
        '${track.channelscount ?? metadata?.channelCount} 声道',
      if ((track.samplerate ?? metadata?.sampleRate) != null)
        '${((track.samplerate ?? metadata?.sampleRate)! / 1000).toStringAsFixed(1)} kHz',
      if ((track.bitrate ?? metadata?.bitRate) != null)
        '${((track.bitrate ?? metadata?.bitRate)! / 1000).round()} kbps',
      if (track.isDefault == true || metadata?.isDefault == true) '默认',
    ].join(' · ');
    return _trackOption(ctx, title: name, detail: details, index: number,
      icon: Icons.graphic_eq_rounded, selected: selectedId == track.id,
      onTap: () async {
        await player.setAudioTrack(track);
        if (ctx.mounted) Navigator.pop(ctx);
      });
  }

  Future<void> _chooseSubtitleTrack() async {
    final available = player.state.tracks.subtitle.where((t) => isRealTrack(t.id)).toList();
    final selectedId = player.state.track.subtitle.id;
    await _sidePanel<void>(Builder(builder: (ctx) => _trackSheet(ctx, title: '字幕', subtitle: '选择画面字幕',
        children: [
          _trackOption(ctx, title: '关闭字幕', detail: '不显示字幕',
            icon: Icons.subtitles_off_rounded, selected: selectedId == 'no',
            onTap: () async { await player.setSubtitleTrack(SubtitleTrack.no()); if (ctx.mounted) Navigator.pop(ctx); }),
          _trackOption(ctx, title: '自动选择', detail: '使用媒体文件的默认字幕',
            icon: Icons.auto_awesome_rounded, selected: selectedId == 'auto',
            onTap: () async { await player.setSubtitleTrack(SubtitleTrack.auto()); if (ctx.mounted) Navigator.pop(ctx); }),
          if (available.isNotEmpty) _trackSection('内嵌字幕'),
          if (available.isEmpty) _trackEmpty('当前媒体没有内嵌字幕'),
          for (var i = 0; i < available.length; i++)
            _subtitleTrackTile(ctx, available[i], i + 1, selectedId),
          if (plan?.externalSubtitles.isNotEmpty == true) ...[
            _trackSection('外置字幕'),
            for (final subtitle in plan!.externalSubtitles)
              _trackOption(ctx, title: subtitle.label, detail: 'Jellyfin 字幕文件',
                icon: Icons.closed_caption_rounded, selected: false,
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    final content = await widget.api.downloadSubtitle(subtitle);
                    await player.setSubtitleTrack(SubtitleTrack.data(content, title: subtitle.label));
                  } catch (e) {
                    if (mounted) setState(() => error = '字幕加载失败：$e');
                  }
                }),
          ],
        ])));
  }

  Widget _subtitleTrackTile(BuildContext ctx, SubtitleTrack track, int number, String selectedId) {
    final metadata = usingTranscode ? null : plan?.matchTrack('Subtitle',
      title: track.title, language: track.language, codec: track.codec);
    final name = trackName(title: metadata?.displayTitle ?? track.title ?? metadata?.title,
      language: track.language ?? metadata?.language, fallback: '未标注语言');
    final details = [
      if ((track.codec ?? metadata?.codec)?.isNotEmpty == true)
        (track.codec ?? metadata!.codec!).toUpperCase(),
      if (track.isDefault == true || metadata?.isDefault == true) '默认',
      if (metadata?.isForced == true) '强制字幕',
    ].join(' · ');
    return _trackOption(ctx, title: name, detail: details, index: number,
      icon: Icons.subtitles_rounded, selected: selectedId == track.id,
      onTap: () async {
        await player.setSubtitleTrack(track);
        if (ctx.mounted) Navigator.pop(ctx);
      });
  }


  Widget _trackSheet(BuildContext ctx, {required String title,
      required String subtitle, required List<Widget> children}) => Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(22, 18, 12, 16), child: Row(children: [
          Icon(title == '音频' ? Icons.graphic_eq_rounded : Icons.subtitles_rounded, color: _accent),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(subtitle, style: const TextStyle(color: _muted, fontSize: 12)),
          ])),
          IconButton(tooltip: '关闭', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
        ])),
        const Divider(height: 1, color: _line),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(10, 12, 10, 22), children: children)),
      ]);

  Widget _trackSection(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 15, 12, 7),
    child: Text(label, style: const TextStyle(color: _muted, fontSize: 11,
      fontWeight: FontWeight.w700, letterSpacing: 1.1)),
  );

  Widget _trackEmpty(String message) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 22),
    child: Row(children: [
      const Icon(Icons.info_outline_rounded, color: _muted, size: 18),
      const SizedBox(width: 10),
      Expanded(child: Text(message, style: const TextStyle(color: _muted, fontSize: 13))),
    ]),
  );

  Widget _trackOption(BuildContext ctx, {required String title, required String detail,
      required IconData icon, required bool selected, required VoidCallback onTap, int? index}) =>
    Padding(padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
      child: Material(color: selected ? _accent.withValues(alpha: .13) : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 66),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? _accent.withValues(alpha: .65) : Colors.white10),
            ),
            child: Row(children: [
              Container(width: 38, height: 38,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: .045),
                  borderRadius: BorderRadius.circular(11)),
                child: Center(child: index == null
                  ? Icon(icon, color: selected ? _accent : Colors.white70, size: 19)
                  : Text('$index', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)))),
              const SizedBox(width: 13),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: selected ? FontWeight.w700 : FontWeight.w600)),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 11.5)),
                  ],
                ])),
              const SizedBox(width: 8),
              Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 19, color: selected ? _accent : Colors.white24),
            ]),
          ),
        ),
      ),
    );

  Future<void> _chooseAudioOutput() async {
    final devices = player.state.audioDevices;
    final selected = player.state.audioDevice.name;
    await _sidePanel<void>(Builder(builder: (ctx) => _trackSheet(ctx, title: '音频输出', subtitle: '选择扬声器、耳机或 HDMI / AVR 设备',
        children: [
          _trackOption(ctx, title: '系统默认设备', detail: '跟随 Windows 当前默认输出',
            icon: Icons.speaker_rounded, selected: selected == 'auto',
            onTap: () async { await player.setAudioDevice(AudioDevice.auto()); if (ctx.mounted) Navigator.pop(ctx); }),
          for (final device in devices.where((device) => device.name != 'auto'))
            _trackOption(ctx,
              title: device.description.isEmpty ? device.name : device.description,
              detail: device.name, icon: Icons.surround_sound_rounded,
              selected: selected == device.name,
              onTap: () async { await player.setAudioDevice(device); if (ctx.mounted) Navigator.pop(ctx); }),
        ])));
  }

  Future<void> _applyEngineSetting(String value) async {
    switch (value) {
      case 'hw:on':
        PlaybackPreferences.hardwareAcceleration = true;
        await _setEngineProperty('hwdec', 'auto-safe');
        break;
      case 'hw:off':
        PlaybackPreferences.hardwareAcceleration = false;
        await _setEngineProperty('hwdec', 'no');
        break;
      case 'audio:auto':
        PlaybackPreferences.multichannelAudio = true;
        await _setEngineProperty('audio-channels', 'auto');
        break;
      case 'audio:stereo':
        PlaybackPreferences.multichannelAudio = false;
        await _setEngineProperty('audio-channels', 'stereo');
        break;
    }
    if (mounted) setState(() {});
  }

  Future<void> _showSettings() async {
    if (!canControl) return;
    final choice = await _sidePanel<String>(Builder(builder: (ctx) => _trackSheet(ctx,
      title: '播放设置', subtitle: '速度、解码、媒体源及输出', children: [
        _trackSection('播放速度'),
        for (final rate in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
          ListTile(dense: true, title: Text(rate == 1 ? '正常速度' : '$rate×'),
            trailing: player.state.rate == rate ? const Icon(Icons.check_rounded, color: _accent) : null,
            onTap: () => Navigator.pop(ctx, 'rate:$rate')),
        _trackSection('解码与输出'),
        ListTile(title: const Text('自动硬件解码'),
          trailing: Icon(PlaybackPreferences.hardwareAcceleration ? Icons.check_circle : Icons.circle_outlined),
          onTap: () => Navigator.pop(ctx, 'hw:on')),
        ListTile(title: const Text('软件解码'),
          trailing: Icon(!PlaybackPreferences.hardwareAcceleration ? Icons.check_circle : Icons.circle_outlined),
          onTap: () => Navigator.pop(ctx, 'hw:off')),
        ListTile(title: const Text('按设备自动匹配声道'),
          trailing: Icon(PlaybackPreferences.multichannelAudio ? Icons.check_circle : Icons.circle_outlined),
          onTap: () => Navigator.pop(ctx, 'audio:auto')),
        ListTile(title: const Text('立体声输出'),
          trailing: Icon(!PlaybackPreferences.multichannelAudio ? Icons.check_circle : Icons.circle_outlined),
          onTap: () => Navigator.pop(ctx, 'audio:stereo')),
        ListTile(title: const Text('音频输出设备'), trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(ctx, 'output')),
        if (sources.length > 1) ListTile(title: const Text('媒体源'),
          trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.pop(ctx, 'source')),
      ])));
    if (choice == null || !mounted || !canControl) return;
    if (choice.startsWith('rate:')) {
      final rate = double.parse(choice.substring(5));
      await player.setRate(rate);
      _showFeedback('播放速度 $rate×');
    } else if (choice == 'output') {
      await _chooseAudioOutput();
    } else if (choice == 'source') {
      await _chooseSource();
    } else {
      await _applyEngineSetting(choice);
    }
  }

  String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(bindings: {
    const SingleActivator(LogicalKeyboardKey.space): () => unawaited(_togglePlaying()),
    const SingleActivator(LogicalKeyboardKey.arrowLeft): () => unawaited(_skip(-10)),
    const SingleActivator(LogicalKeyboardKey.arrowRight): () => unawaited(_skip(10)),
    const SingleActivator(LogicalKeyboardKey.arrowUp): () => unawaited(_setVolume(player.state.volume + 5, notify: true)),
    const SingleActivator(LogicalKeyboardKey.arrowDown): () => unawaited(_setVolume(player.state.volume - 5, notify: true)),
    const SingleActivator(LogicalKeyboardKey.keyM): () => unawaited(_mute()),
    const SingleActivator(LogicalKeyboardKey.f11): () => unawaited(_toggleFullscreen()),
    const SingleActivator(LogicalKeyboardKey.keyF): () => unawaited(_toggleFullscreen()),
    const SingleActivator(LogicalKeyboardKey.keyI): () => unawaited(_showPlaybackInfo()),
    const SingleActivator(LogicalKeyboardKey.keyE): () => unawaited(_chooseEpisode()),
    const SingleActivator(LogicalKeyboardKey.escape): () async {
      if (cinemaFullscreen.value) {
        await _leaveFullscreen();
        _revealControls();
      } else {
        _hideControls();
      }
    },
  }, child: Focus(focusNode: playerFocus, autofocus: true, child: Scaffold(
    backgroundColor: nativeSurface ? Colors.transparent : Colors.black,
    body: MouseRegion(cursor: showControls ? SystemMouseCursors.basic : SystemMouseCursors.none,
      onHover: (event) => _pointerMoved(event.position),
      child: Stack(children: [
      Positioned.fill(child: activeItem.isAudio
        ? DecoratedBox(
            decoration: const BoxDecoration(gradient: RadialGradient(
              colors: [Color(0xFF29243E), Color(0xFF090A0E)], radius: 1.1)),
            child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 210, height: 210,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(colors: [Color(0xFF51466F), Color(0xFF24202F)]),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 36, offset: Offset(0, 18))]),
                child: const Icon(Icons.album_rounded, size: 112, color: _accent)),
              const SizedBox(height: 26),
              Text(activeItem.name, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(activeItem.subtitle, style: const TextStyle(color: _muted, fontSize: 14)),
            ])),
          )
        : nativeSurface && hdrController != null
          ? HdrVideo(controller: hdrController!)
          : textureSurface ? Video(controller: video, fit: BoxFit.contain, controls: NoVideoControls)
          : const ColoredBox(color: Colors.black)),
      Positioned.fill(child: PlaybackSurfaceGestures(
        onSingleTap: _toggleControls, onDoubleTap: _togglePlaying,
        onScroll: (direction) => unawaited(_setVolume(player.state.volume + direction * 5, notify: true)),
        onPointerDown: (position) { lastPointer = position; playerFocus.requestFocus(); })),
      Positioned.fill(child: IgnorePointer(child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180), opacity: showControls ? 1 : 0,
        child: const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xB8000000), Colors.transparent, Colors.transparent, Color(0xB8000000)],
          stops: [0, .19, .72, 1])))))),
      if (controlFeedback != null) Positioned.fill(child: IgnorePointer(child: Center(
        child: Container(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
          child: Text(controlFeedback!, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)))))),
      Positioned(top: 0, left: 0, right: 0, child: _controlOverlay('top',
        child: Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 12), child: Row(children: [
          _playerRoundButton(Icons.arrow_back_rounded, '返回', _backFromPlayer),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(activeItem.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            if (activeItem.subtitle.isNotEmpty) Text(activeItem.subtitle,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
          if (ready && plan != null) _statusPill(usingTranscode ? '服务器转码' : plan!.playMethodLabel,
            usingTranscode ? Icons.swap_horiz_rounded : Icons.high_quality_rounded),
          const SizedBox(width: 8),
          _playerRoundButton(Icons.info_outline_rounded, '播放信息 (I)', _showPlaybackInfo, enabled: canControl),
        ])))),
      Positioned(left: 0, right: 0, bottom: 0, child: _controlOverlay('bottom',
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          decoration: const BoxDecoration(gradient: LinearGradient(
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0x55000000), Color(0xE8101117)])),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!ready && error == null) const Padding(padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(minHeight: 2)),
            if (error != null) Padding(padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(child: Text('播放遇到问题：$error', maxLines: 3,
                  overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.redAccent))),
                TextButton.icon(onPressed: () { fallbackAttempted = false; unawaited(_start()); },
                  icon: const Icon(Icons.refresh_rounded), label: const Text('重试')),
              ])),
            if (syncError != null) Padding(padding: const EdgeInsets.only(bottom: 6),
              child: Text(syncError!, style: const TextStyle(color: Colors.amberAccent))),
            StreamBuilder<Duration>(stream: player.stream.position, initialData: player.state.position,
              builder: (context, position) => StreamBuilder<Duration>(
                stream: player.stream.duration, initialData: player.state.duration,
                builder: (context, duration) => PlaybackTimeline(
                  key: ValueKey('${activeItem.id}:${plan?.mediaSourceId}:$usingTranscode:$playbackOffset'),
                  position: position.data ?? Duration.zero,
                  duration: duration.data ?? Duration.zero,
                  offset: usingTranscode ? playbackOffset : Duration.zero,
                  enabled: canControl, format: _format,
                  onScrubbing: (held) => _holdControls('timeline', held),
                  onSeek: (value) => unawaited(_seekTo(value))))),
            const SizedBox(height: 2),
            SizedBox(width: double.infinity, child: Wrap(
              alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (activeItem.isAudio && playQueue.length > 1)
                    _playerRoundButton(Icons.skip_previous_rounded, '上一首', () => _advance(backwards: true), enabled: canControl),
                  _playerRoundButton(Icons.replay_10_rounded, '快退 10 秒 (←)', () => _skip(-10), enabled: canControl),
                  StreamBuilder<bool>(stream: player.stream.playing, initialData: player.state.playing,
                    builder: (context, snapshot) => IconButton.filled(
                      tooltip: snapshot.data == true ? '暂停 (Space)' : '播放 (Space)',
                      style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _bg,
                        disabledBackgroundColor: Colors.white24, minimumSize: const Size(48, 48)),
                      onPressed: canControl ? _togglePlaying : null,
                      icon: Icon(snapshot.data == true ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 27))),
                  _playerRoundButton(Icons.forward_10_rounded, '快进 10 秒 (→)', () => _skip(10), enabled: canControl),
                  if (activeItem.type == 'Episode' || (activeItem.isAudio && playQueue.length > 1))
                    _playerRoundButton(Icons.skip_next_rounded, activeItem.isAudio ? '下一首' : '下一集', _advance, enabled: canControl),
                  const SizedBox(width: 8),
                  StreamBuilder<double>(stream: player.stream.volume, initialData: player.state.volume,
                    builder: (context, snapshot) {
                      final volume = (snapshot.data ?? player.state.volume).clamp(0.0, 100.0).toDouble();
                      return Row(mainAxisSize: MainAxisSize.min, children: [
                        _playerRoundButton(volume == 0 ? Icons.volume_off_rounded :
                          volume < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded,
                          volume == 0 ? '取消静音 (M)' : '静音 (M)', _mute, enabled: canControl),
                        SizedBox(width: 80, child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12)),
                          child: Slider(value: volume, max: 100, label: '${volume.round()}%',
                            onChanged: canControl ? (v) => unawaited(_setVolume(v)) : null,
                            onChangeStart: (_) => _holdControls('volume', true),
                            onChangeEnd: (_) => _holdControls('volume', false)))),
                      ]);
                    }),
                ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (activeItem.isAudio && playQueue.length > 1) ...[
                    _playerRoundButton(Icons.shuffle_rounded, musicQueue.shuffle ? '关闭随机播放' : '随机播放',
                      () => setState(() => musicQueue.shuffle = !musicQueue.shuffle)),
                    _playerRoundButton(musicQueue.repeat == RepeatMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                      '循环：${musicQueue.repeat.name}', () => setState(() => musicQueue.repeat =
                        RepeatMode.values[(musicQueue.repeat.index + 1) % RepeatMode.values.length])),
                    _playerRoundButton(Icons.queue_music_rounded, '播放队列', _showQueue, enabled: canControl),
                  ],
                  if (activeItem.type == 'Episode') _playerRoundButton(Icons.video_library_outlined,
                    '选集 (E)', _chooseEpisode, enabled: canControl && activeItem.seriesId != null),
                  _playerRoundButton(Icons.audiotrack_rounded, '音轨', _chooseAudioTrack, enabled: canControl),
                  if (!activeItem.isAudio) _playerRoundButton(Icons.subtitles_rounded, '字幕',
                    _chooseSubtitleTrack, enabled: canControl),
                  _playerRoundButton(Icons.settings_outlined, '播放设置', _showSettings, enabled: canControl),
                  const SizedBox(width: 4),
                  _playerRoundButton(cinemaFullscreen.value ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                    cinemaFullscreen.value ? '退出全屏 (Esc)' : '全屏 (F / F11)', _toggleFullscreen),
                ]),
              ])),
          ]),
        ))),
    ])),
  )));

  Widget _controlOverlay(String region, {required Widget child}) => IgnorePointer(
    ignoring: !showControls,
    child: AnimatedOpacity(duration: const Duration(milliseconds: 180),
      opacity: showControls ? 1 : 0,
      child: MouseRegion(
        onEnter: (_) { if (showControls) _holdControls(region, true); },
        onExit: (_) => _holdControls(region, false), child: child)));

  Widget _statusPill(String label, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white12)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 13, color: _accent), const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 10, color: Colors.white70)),
    ]),
  );

  Widget _playerRoundButton(IconData icon, String tooltip, VoidCallback onPressed,
      {bool enabled = true}) => IconButton(
    tooltip: tooltip, onPressed: enabled ? onPressed : null,
    style: IconButton.styleFrom(foregroundColor: Colors.white70,
      disabledForegroundColor: Colors.white24),
    icon: Icon(icon, size: 21),
  );

  Future<void> _toggleFullscreen() async {
    _revealControls();
    try { await cinemaFullscreen.toggle(); }
    catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('全屏切换失败，请重试'))); }
  }
}

/// Pinned above every route through MaterialApp.builder.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context) {
    final audio = audioSession;
    final item = audio.current;
    if (item == null) return const SizedBox.shrink();
    return Material(color: _panel, child: SafeArea(top: false, child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        if (audio.duration > Duration.zero) SizedBox(height: 3, child: LinearProgressIndicator(
          value: (audio.position.inMilliseconds / audio.duration.inMilliseconds).clamp(0.0, 1.0),
          color: _accent, backgroundColor: Colors.white12)),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          child: Row(children: [
            const Icon(Icons.album, color: _accent), const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(audio.error ?? item.subtitle, maxLines: 1,
                style: TextStyle(fontSize: 11, color: audio.error == null ? Colors.white54 : Colors.redAccent)),
            ])),
            IconButton(tooltip: '随机播放', icon: Icon(Icons.shuffle,
              color: audio.controller?.shuffle == true ? _accent : null), onPressed: audio.toggleShuffle),
            IconButton(tooltip: '上一首', onPressed: () => audio.previous(), icon: const Icon(Icons.skip_previous)),
            IconButton(tooltip: audio.playing ? '暂停' : '播放', icon: Icon(
              audio.playing ? Icons.pause_circle : Icons.play_circle, color: _accent, size: 30),
              onPressed: audio.loading ? null : () => audio.player.playOrPause()),
            IconButton(tooltip: '下一首', onPressed: () => audio.next(), icon: const Icon(Icons.skip_next)),
            IconButton(tooltip: '循环播放', icon: Icon(audio.controller?.repeat == RepeatMode.one
              ? Icons.repeat_one : Icons.repeat,
              color: audio.controller?.repeat == RepeatMode.off ? null : _accent),
              onPressed: audio.cycleRepeat),
            IconButton(tooltip: '播放队列', icon: const Icon(Icons.queue_music), onPressed: () =>
              showModalBottomSheet<void>(context: context, builder: (sheetContext) =>
                SafeArea(child: ListView(shrinkWrap: true, children: [
                  const ListTile(title: Text('音乐播放队列')),
                  for (var i = 0; i < audio.queue.length; i++)
                    ListTile(title: Text(audio.queue[i].name),
                      selected: audio.controller?.index == i,
                      onTap: () { Navigator.pop(sheetContext); audio.select(i); }),
                ])))),
            IconButton(tooltip: '停止音乐', onPressed: () => audio.stop(), icon: const Icon(Icons.close)),
          ])),
      ])));
  }
}

import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_palette.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/quick_connect_dialog.dart';
import 'package:jellyfin_universal_player/session_store.dart';
import 'package:jellyfin_universal_player/screen_library_data.dart';

import 'mobile_advanced_audio.dart';
import 'mobile_catalog.dart';
import 'mobile_decoder_choice.dart';
import 'mobile_home.dart';
import 'mobile_lan_http.dart';
import 'mobile_media_info.dart';
import 'mobile_menu_page.dart';

export 'mobile_lan_http.dart' show mobileServer;
import 'mobile_episode_autoplay.dart';
import 'mobile_hdr_surface_page.dart';
import 'mobile_music_bar.dart';
import 'mobile_music_page.dart';
import 'mobile_music_playback.dart';
import 'mobile_playback_exit.dart';
import 'mobile_playback_preferences.dart';
import 'mobile_search.dart';
import 'mobile_playback_presentation.dart';
import 'mobile_video.dart';
import 'mobile_video_output_settings.dart';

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
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _messages = GlobalKey<ScaffoldMessengerState>();
  bool _confirmLanOnRestore = false;
  bool _confirmingLan = false;
  Future<void> _pendingSave = Future<void>.value();
  late final _api =
      widget.api ?? JellyfinApi(client: _lan, deviceLabel: 'Android');
  late final _music = MobileMusicPlayback(api: _api);
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _ready = false, _restoring = true, _busy = false, _allowLan = false;
  bool get _isLanInput =>
      _server.text.trim().toLowerCase().startsWith('http://');
  String? _error;
  bool _retrySavedSession = false;
  List<JellyfinLibrary>? _restoredLibraries;

  @override
  void initState() {
    super.initState();
    mobileLanSessions[_api] = _lan;
    _api.onSessionExpired = _onSessionExpired;
    _lan.onTrustRequired = _showLanWarning;
    _lan.onTrustRestored =
        () => _messages.currentState?.hideCurrentMaterialBanner();
    unawaited(_restore());
  }

  Future<void> _restore({bool approveChangedLan = false}) async {
    try {
      final saved = await widget.sessions.load();
      if (!mounted || saved == null) return;
      _server.text = saved.serverUrl;
      _user.text = saved.username;
      await _restoreTransport(saved, approveChangedLan: approveChangedLan);
      if (!mounted) return;
      _api.restoreSession(
        serverUrl: saved.serverUrl,
        savedToken: saved.token,
        savedUserId: saved.userId,
        savedUsername: saved.username,
      );
      // Validate and reuse the first authenticated results to avoid loading
      // the same library list twice when the home page is mounted.
      final libraries = await _api.fetchLibraries();
      if (!mounted) return;
      _restoredLibraries = libraries;
      _ready = true;
      if (approveChangedLan && _lan.grant != null) {
        try {
          await _saveCurrentSession(saved.username);
        } catch (_) {
          _error = '已连接，但未能记住新的局域网授权。';
        }
      }
    } on MobileLanReconfirmationRequired catch (error) {
      _api.logout();
      _confirmLanOnRestore = true;
      _retrySavedSession = true;
      _error = '$error';
    } on MobileLanUnavailable catch (error) {
      _api.logout();
      _retrySavedSession = true;
      _error = '$error 已保留登录信息。';
    } on JellyfinApiException catch (error) {
      _api.logout();
      if (error.isAuthenticationFailure) {
        final cleared = await _clearSavedSession();
        _error = _expiredMessage(cleared);
      } else {
        _retrySavedSession = true;
        _error = '自动登录暂不可用：$error。已保留登录信息。';
      }
    } on FormatException catch (_) {
      _api.logout();
      _error = '保存的服务器地址无效或不再受信任，请重新连接。';
    } catch (_) {
      _api.logout();
      _retrySavedSession = true;
      _error = '暂时无法访问保存的登录信息，请重试。';
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _restoreTransport(SavedSession saved,
      {required bool approveChangedLan}) async {
    final target = mobileServer(saved.serverUrl, allowLanHttp: true);
    if (target.scheme == 'https') {
      _lan.revoke();
      return;
    }
    final network = saved.lanNetwork, peer = saved.lanPeer;
    if (widget.api != null || network == null || peer == null) {
      throw const FormatException('保存的局域网会话未绑定可信网络');
    }
    await _lan.authorize(target,
        remembered: approveChangedLan ? null : MobileLanGrant(network, peer));
  }

  Future<bool> _askLanConfirmation(String server) async {
    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !mounted || _confirmingLan) return false;
    _confirmingLan = true;
    try {
      return await showDialog<bool>(
            context: dialogContext,
            builder: (context) => AlertDialog(
              title: const Text('重新确认局域网连接'),
              content:
                  Text('服务器：$server\n当前网络或服务器 IP 已变更。HTTP 不加密，只在你信任的局域网继续。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('信任并重连')),
              ],
            ),
          ) ==
          true;
    } finally {
      _confirmingLan = false;
    }
  }

  Future<void> _retryRestore() async {
    if (_busy || _restoring) return;
    final confirm = _confirmLanOnRestore;
    if (confirm && !await _askLanConfirmation(_server.text)) return;
    if (!mounted || _busy || _restoring) return;
    setState(() {
      _restoring = true;
      _retrySavedSession = false;
      _error = null;
    });
    unawaited(_restore(approveChangedLan: confirm));
  }

  void _showLanWarning() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ready || !_lan.requiresConfirmation) return;
      final messenger = _messages.currentState;
      if (messenger == null) return;
      messenger.clearMaterialBanners();
      messenger.showMaterialBanner(MaterialBanner(
        content: const Text('局域网变更，重新确认后可继续，不必再登录。'),
        actions: [
          TextButton(onPressed: _reconfirmLan, child: const Text('确认网络'))
        ],
      ));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _reconfirmLan() async {
    final server = _api.baseUrl;
    final token = _api.token;
    if (token == null ||
        !await _askLanConfirmation(server) ||
        !mounted ||
        !_ready ||
        _api.token != token ||
        _api.baseUrl != server) {
      return;
    }
    try {
      await _lan.reconfirm();
      if (!mounted || _api.token != token || !_ready) return;
      _messages.currentState?.hideCurrentMaterialBanner();
      await _saveCurrentSession(_user.text);
    } catch (error) {
      if (!mounted || !_ready) return;
      _showLanWarning();
      _messages.currentState?.showSnackBar(SnackBar(
        content:
            Text(error is FormatException ? error.message : '局域网重连或保存失败，请重试。'),
      ));
    }
  }

  Future<void> _saveCurrentSession(String fallbackName) {
    final grant = _lan.grant;
    final saved = SavedSession(
      serverUrl: _api.baseUrl,
      token: _api.token!,
      userId: _api.userId!,
      username: _api.username ?? fallbackName,
      lanNetwork: grant?.networkId,
      lanPeer: grant?.peerIp,
    );
    final write = _pendingSave.then((_) => widget.sessions.save(saved));
    _pendingSave = write.catchError((Object _) {});
    return write;
  }

  Future<bool> _clearSavedSession() async {
    try {
      await _pendingSave;
      await widget.sessions.clear();
      return true;
    } catch (_) {
      return false;
    }
  }

  String _expiredMessage(bool cleared) =>
      cleared ? '登录已失效，请重新登录。' : '登录已失效，且清除保存的登录信息失败，请重新登录。';

  void _onSessionExpired() {
    // Restore handles its own probe failure. Runtime failures must close
    // all content routes so the screen and their players cannot stay active.
    if (!mounted || !_ready) return;
    _lan.revoke();
    _messages.currentState?.clearMaterialBanners();
    setState(() {
      _ready = false;
      _busy = true;
      _allowLan = false;
      _retrySavedSession = false;
      _restoredLibraries = null;
      _password.clear();
      _error = _expiredMessage(true);
    });
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    unawaited(_forgetExpiredSession());
  }

  Future<void> _forgetExpiredSession() async {
    unawaited(_music.reset().catchError((Object _) {}));
    final cleared = await _clearSavedSession();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = _expiredMessage(cleared);
    });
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
        // A fresh login must never forward a previous HTTPS session token.
        _api.logout();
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
      final signedInAs = _api.username ?? username;
      // A storage failure should not discard a valid in-memory session.
      try {
        await _saveCurrentSession(signedInAs);
      } catch (_) {
        if (mounted) {
          _error = '已连接，但这台设备无法保存登录，下次需重新连接。';
        }
      }
      if (!mounted) return;
      _user.text = signedInAs;
      _password.clear();
      _retrySavedSession = false;
      _confirmLanOnRestore = false;
      _restoredLibraries = null;
      _ready = true;
    } on MobileLanUnavailable catch (e) {
      _error = '$e';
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
    if (!await _clearSavedSession()) {
      if (mounted) setState(() => _error = '未能清除本地会话，请重试退出。');
      return;
    }
    if (!mounted) return;
    // Pause and fence background music before removing the authenticated UI.
    unawaited(_music.reset().catchError((Object _) {}));
    _api.logout();
    _lan.revoke();
    _messages.currentState?.clearMaterialBanners();
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      _ready = false;
      _allowLan = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _api.onSessionExpired = null;
    _music.dispose();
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
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _messages,
        builder: (context, navigator) => MobileMusicShell(
          navigator: navigator!,
          navigatorKey: _navigatorKey,
          playback: _ready ? _music : null,
        ),
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: cinemaAccent, brightness: Brightness.dark),
          scaffoldBackgroundColor: cinemaBase,
          appBarTheme: const AppBarTheme(
            backgroundColor: cinemaBase,
            surfaceTintColor: Colors.transparent,
          ),
          useMaterial3: true,
        ),
        home: _restoring
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : _ready
                ? _Library(
                    api: _api,
                    music: _music,
                    signOut: _signOut,
                    notice: _error,
                    initialLibraries: _restoredLibraries,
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
                      onChanged: (_) => setState(() {
                        _allowLan = false;
                        _retrySavedSession = false;
                        _confirmLanOnRestore = false;
                      }),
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
                        title: const Text('信任并记住这个局域网 HTTP 地址'),
                        subtitle: const Text(
                          'HTTP 不加密，只在可信 Wi-Fi 或有线网络使用。短时断网保留登录；换网络或服务器 IP 要重新确认。',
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
                    if (_retrySavedSession)
                      TextButton.icon(
                        onPressed: _busy ? null : _retryRestore,
                        icon: const Icon(Icons.refresh),
                        label: const Text('重试自动登录'),
                      ),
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
      required this.music,
      required this.signOut,
      this.notice,
      this.initialLibraries,
      this.playbackBuilder});
  final JellyfinApi api;
  final MobileMusicPlayback music;
  final VoidCallback signOut;
  final String? notice;
  final List<JellyfinLibrary>? initialLibraries;
  final Widget Function(JellyfinApi api, JellyfinItem item)? playbackBuilder;

  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  List<JellyfinLibrary> _libraries = const [];
  String? _viewsError;
  Future<void>? _loadingLibraries;
  late final Future<bool> _savedHighCache =
      MobilePlaybackPreferences.loadHighBitrateCache();
  bool? _highCache;

  late final Future<MobileAudioOutput> _savedAudioOutput =
      MobilePlaybackPreferences.loadAudioOutput();
  MobileAudioOutput? _audioOutput;

  late final Future<MobileVideoOutputSettings> _savedVideoOutput =
      MobileVideoOutputSettings.load();
  MobileVideoOutputSettings? _videoOutput;

  Future<void> _showVideoOutputSettings() async {
    final current = _videoOutput ?? await _savedVideoOutput;
    if (!mounted) return;
    final chosen = await Navigator.of(context).push<MobileVideoOutputSettings>(
      MaterialPageRoute(
        builder: (_) => MobileVideoOutputSettingsPage(initial: current),
      ),
    );
    if (!mounted || chosen == null) return;
    _videoOutput = chosen;
    final saved = await chosen.save();
    if (mounted && !saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('视频输出设置仅在本次会话生效。')),
      );
    }
  }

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

  Future<List<JellyfinItem>>? _resume, _nextUp;
  final _recent = ScreenLibraryHomeCache();

  Future<List<JellyfinItem>> _recentFor(JellyfinLibrary library) =>
      _recent.recent(library, () => fetchRecentShelf(widget.api, library));

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLibraries;
    if (initial == null) {
      unawaited(_loadLibraries());
    } else {
      _libraries = initial;
    }
  }

  Future<void> _loadLibraries() =>
      _loadingLibraries ??= _fetchLibraries().whenComplete(() {
        _loadingLibraries = null;
      });

  Future<void> _fetchLibraries() async {
    try {
      final views = await widget.api.fetchLibraries();
      if (!mounted) return;
      setState(() {
        _libraries = views;
        _viewsError = null;
      });
    } catch (_) {
      if (mounted) setState(() => _viewsError = '暂时无法读取媒体库。');
    }
  }

  Future<void> _reload() async {
    final resume = widget.api.fetchResume();
    final next = widget.api.fetchNextUp();
    setState(() {
      _resume = resume;
      _nextUp = next;
    });
    // Register error handlers immediately; the builders display the errors.
    final watch =
        Future.wait([_settleHomeRequest(resume), _settleHomeRequest(next)]);
    await _loadLibraries();
    if (mounted) {
      setState(_recent.clear);
      // The two libraries used by the hero are loaded even if the user
      // hasn't yet scrolled down to their individual shelves.
      await Future.wait([
        for (final library in _libraries.where((view) => !view.isMusic).take(2))
          _settleHomeRequest(_recentFor(library)),
      ]);
    }
    await watch;
  }

  Future<void> _settleHomeRequest(Future<List<JellyfinItem>> request) async {
    try {
      await request;
    } catch (_) {
      // The relevant FutureBuilder offers recovery without clearing the page.
    }
  }

  void _openLibrary(JellyfinLibrary library) {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => library.isMusic
          ? MobileMusicPage(
              api: widget.api,
              playback: widget.music,
              libraryId: library.id,
              title: library.name,
            )
          : _VideoLibraryPage(
              api: widget.api,
              library: library,
              details: _details,
              openDetails: _open,
            ),
    )));
  }

  Future<void> _chooseLibrary() async {
    var request = _loadingLibraries;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (context, setMenuState) => FutureBuilder<void>(
          future: request,
          builder: (context, snapshot) => MobileMenuPage(
            title: '媒体库',
            backgroundColor: CinemaPalette.libraryCanvas,
            children: [
              if (snapshot.connectionState == ConnectionState.waiting)
                const LinearProgressIndicator()
              else if (_viewsError case final error?)
                ListTile(
                  title: Text(error),
                  trailing: const Icon(Icons.refresh),
                  onTap: () => setMenuState(() => request = _loadLibraries()),
                )
              else if (_libraries.isEmpty)
                const ListTile(title: Text('当前账号没有可浏览的媒体库。')),
              for (final view in _libraries)
                ListTile(
                  key: ValueKey('mobile-library-more-${view.id}'),
                  leading: Icon(cinemaLibraryIcon(view)),
                  title: Text(view.name),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _openLibrary(view),
                ),
            ],
          ),
        ),
      ),
    ));
  }

  Widget _details(JellyfinItem item) => _Details(
        key: ValueKey(item.id),
        api: widget.api,
        item: item,
        play: _play,
        trial: _hdrLab ? _offerHdr10Trial : null,
      );

  void _open(JellyfinItem item) {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(item.seriesName ?? item.name)),
        body: _details(item),
      ),
    )));
  }

  void _openSearch() {
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => MobileSearchPage(
        api: widget.api,
        details: _details,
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
      final navigator = Navigator.of(context);
      await _withVideoAudio(() async {
        if (!navigator.mounted) return;
        await navigator.push<void>(MaterialPageRoute(
          builder: (_) => MobileHdrSurfacePage(api: widget.api, item: item),
        ));
      });
    } else {
      await _play(item, hdr10Trial: true);
    }
  }

  Future<void> _play(JellyfinItem item, {bool hdr10Trial = false}) async {
    final custom = widget.playbackBuilder;
    final highCache = custom == null && (_highCache ?? await _savedHighCache);
    final videoOutput = custom == null && !hdr10Trial
        ? (_videoOutput ?? await _savedVideoOutput)
        : null;
    final audioOutput = custom == null && !hdr10Trial
        ? (_audioOutput ?? await _savedAudioOutput)
        : MobileAudioOutput.pcm;
    final savedDecoder = custom == null && !hdr10Trial
        ? await MobilePlaybackPreferences.loadDecoder()
        : MobileDecoderChoice.auto;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    await _withVideoAudio(() async {
      final presentation =
          custom == null && !hdr10Trial ? MobilePlaybackPresentation() : null;
      try {
        var target = item;
        var episodeTracks = const MobileEpisodeTracks();
        var continueFullscreen = !hdr10Trial;
        var decoder = savedDecoder;
        Duration? decoderResume;
        String? decoderMediaSource;
        while (mounted && navigator.mounted) {
          final playing = target;
          final inheritedTracks = episodeTracks;
          final resumeFullscreen = continueFullscreen;
          final playingDecoder = decoder;
          final playingResume = decoderResume;
          final playingSource = decoderMediaSource;
          final exit = await navigator.push<MobilePlaybackExitResult>(
            MaterialPageRoute(
              builder: (context) =>
                  custom?.call(widget.api, playing) ??
                  MobileVideoPage(
                    api: widget.api,
                    item: playing,
                    videoOutput: videoOutput,
                    decoderChoice: playingDecoder,
                    decoderResume: playingResume,
                    decoderMediaSourceId: playingSource,
                    highBitrateCache: highCache,
                    audioOutput: audioOutput,
                    hdr10Trial: hdr10Trial,
                    episodeTracks: inheritedTracks,
                    startFullscreen: resumeFullscreen,
                    presentation: presentation,
                  ),
            ),
          );
          if (exit?.decoderChoice case final choice? when !hdr10Trial) {
            final change = exit!;
            await change.synchronized
                .timeout(MobilePlaybackExit.gracePeriod, onTimeout: () {});
            if (!mounted || !navigator.mounted) break;
            decoder = choice;
            final saved = await MobilePlaybackPreferences.saveDecoder(choice);
            if (!mounted || !navigator.mounted) break;
            if (!saved) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(content: Text('解码方式仅在当前播放会话生效。')),
              );
            }
            decoderResume = change.resumeAt;
            decoderMediaSource = change.mediaSourceId;
            episodeTracks = change.episodeTracks ?? const MobileEpisodeTracks();
            continueFullscreen = change.continueFullscreen;
            continue;
          }
          final next = exit?.next;
          if (!hdr10Trial && next != null && next.id != playing.id) {
            episodeTracks = exit?.episodeTracks ?? const MobileEpisodeTracks();
            continueFullscreen = exit?.continueFullscreen == true;
            target = next;
            decoderResume = null;
            decoderMediaSource = null;
            continue;
          }
          await presentation?.release();
          if (exit != null) await exit.synchronized;
          if (mounted) {
            setState(() {
              _resume = null;
              _nextUp = null;
            });
          }
          return;
        }
      } finally {
        await presentation?.release();
      }
    });
  }

  Future<void> _withVideoAudio(Future<void> Function() play) async {
    final music = widget.music;
    if (music.videoActive) return;
    try {
      await music.beginVideo();
      if (mounted && music.videoActive) await play();
    } finally {
      music.endVideo();
    }
  }

  final _homeScroll = ScrollController();

  @override
  void dispose() {
    _homeScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, size) {
          final layout = CinemaBrowseLayout.android(size.biggest);
          final statusInset = MediaQuery.paddingOf(context).top;
          return Scaffold(
            backgroundColor: CinemaPalette.libraryCanvas,
            bottomNavigationBar: CinemaDock(
              key: ValueKey('mobile-cinema-dock-${layout.name}'),
              layout: layout,
              selected: 0,
              onHome: () {
                if (_homeScroll.hasClients) {
                  unawaited(_homeScroll.animateTo(
                    0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                  ));
                }
              },
              onLibraries: _chooseLibrary,
              onSettings: _showSettings,
              onSearch: _openSearch,
              homeKey: const ValueKey('mobile-home-dock'),
              librariesKey: const ValueKey('mobile-library-more'),
            ),
            body: SafeArea(
              top: false,
              bottom: false,
              child: Stack(
                children: [
                  Positioned.fill(child: _home(layout, statusInset + 57)),
                  Positioned(
                    left: layout.inset,
                    top: statusInset + 5,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: size.maxWidth - layout.inset * 2),
                      child: CinemaServerBadge(
                        name: widget.api.serverName ??
                            Uri.tryParse(widget.api.baseUrl)?.host ??
                            'Jellyfin',
                        onPressed: _showSettings,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

  Future<void> _showSettings() =>
      Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => MobileMenuPage(
          title: '设置',
          children: [
            for (final (label, icon, open) in [
              ('视频输出设置', Icons.tv_outlined, _showVideoOutputSettings),
              ('视频缓存', Icons.storage_outlined, _showVideoCachePreferences),
              ('高级音频', Icons.volume_up_outlined, _showAdvancedAudio),
              ('退出登录', Icons.logout_rounded, _confirmSignOut),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: open,
              ),
          ],
        ),
      ));

  Future<void> _confirmSignOut() async {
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
  }

  Widget _home(CinemaBrowseLayout layout, double headerInset) =>
      FutureBuilder<List<JellyfinItem>>(
        future: _resume ??= widget.api.fetchResume(),
        builder: (context, resume) => FutureBuilder<List<JellyfinItem>>(
          future: _nextUp ??= widget.api.fetchNextUp(),
          builder: (context, next) => CinemaHome(
            api: widget.api,
            layout: layout,
            controller: _homeScroll,
            onRefresh: _reload,
            resume: resume.data ?? const [],
            next: next.data ?? const [],
            libraries: _libraries,
            recent: _recentFor,
            retryRecent: (id) => setState(() => _recent.invalidate(id)),
            play: _play,
            details: _open,
            openLibrary: _openLibrary,
            browseLibraries: _chooseLibrary,
            headerInset: headerInset,
            notice: widget.notice ??
                (_viewsError != null
                    ? '$_viewsError 可下拉刷新重试。'
                    : (resume.hasError || next.hasError
                        ? '部分观看推荐加载失败，可下拉刷新重试。'
                        : null)),
          ),
        ),
      );
}

class _VideoLibraryPage extends StatefulWidget {
  const _VideoLibraryPage({
    required this.api,
    required this.library,
    required this.details,
    required this.openDetails,
  });

  final JellyfinApi api;
  final JellyfinLibrary library;
  final Widget Function(JellyfinItem) details;
  final ValueChanged<JellyfinItem> openDetails;

  @override
  State<_VideoLibraryPage> createState() => _VideoLibraryPageState();
}

class _VideoLibraryPageState extends State<_VideoLibraryPage> {
  JellyfinItem? _selected;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CinemaPalette.libraryCanvas,
        appBar: AppBar(
          title: Text(widget.library.name),
          actions: [
            IconButton(
              tooltip: '搜索此媒体库',
              icon: const Icon(Icons.search_rounded),
              onPressed: () {
                unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
                  builder: (_) => MobileSearchPage(
                    api: widget.api,
                    library: widget.library,
                    details: widget.details,
                  ),
                )));
              },
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, size) {
              final window = MediaQuery.sizeOf(context);
              final split = CinemaBrowseLayout.androidUsesDetailPane(window);
              final selected = split ? _selected : null;
              return Row(
                children: [
                  Expanded(
                    child: MobileCatalog(
                      api: widget.api,
                      library: widget.library,
                      layout: CinemaBrowseLayout.android(window),
                      onOpen: split
                          ? (item) => setState(() => _selected = item)
                          : widget.openDetails,
                    ),
                  ),
                  if (selected != null)
                    SizedBox(
                      width: size.maxWidth * .37,
                      child: Material(
                        color: CinemaPalette.librarySidebar,
                        child: Column(
                          children: [
                            Align(
                              alignment: Alignment.centerRight,
                              child: IconButton(
                                tooltip: '关闭详情',
                                onPressed: () =>
                                    setState(() => _selected = null),
                                icon: const Icon(Icons.close),
                              ),
                            ),
                            Expanded(child: widget.details(selected)),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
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

  Future<void> _openSpecifications(JellyfinItem item) async {
    var request = widget.api.fetchMediaSpecifications(item);
    var selected = 0;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .84,
        child: SafeArea(
          top: false,
          child: StatefulBuilder(builder: (context, refresh) {
            return FutureBuilder<List<PlaybackPlan>>(
              future: request,
              builder: (context, snapshot) {
                final plans = snapshot.data ?? const <PlaybackPlan>[];
                return Column(children: [
                  Text('媒体规格', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  if (snapshot.connectionState != ConnectionState.done)
                    const Expanded(
                        child: Center(child: CircularProgressIndicator()))
                  else if (snapshot.hasError)
                    Expanded(
                        child: Center(
                            child: TextButton(
                      onPressed: () => refresh(() {
                        selected = 0;
                        request = widget.api.fetchMediaSpecifications(item);
                      }),
                      child: const Text('媒体规格读取失败，点此重试'),
                    )))
                  else if (plans.isEmpty)
                    const Expanded(child: Center(child: Text('服务器未报告媒体规格')))
                  else ...[
                    if (plans.length > 1)
                      DropdownButton<int>(
                        value: selected,
                        onChanged: (index) {
                          if (index != null) refresh(() => selected = index);
                        },
                        items: [
                          for (var i = 0; i < plans.length; i++)
                            DropdownMenuItem(
                                value: i, child: Text('版本 ${i + 1}')),
                        ],
                      ),
                    Expanded(
                        child: MobileMediaInfoPanel(
                      key: ValueKey(selected),
                      plan: plans[selected],
                      heading: '原始片源 · Jellyfin 元数据',
                    )),
                  ],
                ]);
              },
            );
          }),
        ),
      ),
    );
  }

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
                if (item.type != 'Audio')
                  OutlinedButton.icon(
                    onPressed: () => _openSpecifications(item),
                    icon: const Icon(Icons.info_outline_rounded),
                    label: const Text('媒体规格'),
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
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: '媒体规格',
                      onPressed: () => _openSpecifications(episode),
                      icon: const Icon(Icons.info_outline_rounded),
                    ),
                    if (widget.trial != null)
                      PopupMenuButton<String>(
                        tooltip: '剧集播放选项',
                        onSelected: (_) => widget.trial?.call(episode),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                              value: 'hdr10', child: Text('HDR10 试播')),
                        ],
                      ),
                  ]),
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

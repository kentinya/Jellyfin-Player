import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/cinema_appearance.dart';
import 'package:jellyfin_universal_player/cinema_browse.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/cinema_home_atmosphere.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/quick_connect_dialog.dart';
import 'package:jellyfin_universal_player/server_library_page.dart';
import 'package:jellyfin_universal_player/server_sessions.dart';
import 'package:jellyfin_universal_player/session_store.dart';
import 'package:jellyfin_universal_player/screen_library_data.dart';

import 'mobile_advanced_audio.dart';
import 'mobile_catalog.dart';
import 'mobile_decoder_choice.dart';
import 'mobile_detail_entry.dart';
import 'mobile_home.dart';
import 'mobile_lan_http.dart';
import 'mobile_media_details.dart';
import 'mobile_menu_page.dart';
import 'mobile_page_route.dart';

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

  /// Optional caller-owned API for this widget's lifetime. Keep its HTTP
  /// client open while mounted, including after switching servers.
  final JellyfinApi? api;
  final SessionStore sessions;
  final Widget Function(JellyfinApi api, JellyfinItem item)? playbackBuilder;

  @override
  State<MobileApp> createState() => _MobileAppState();
}

class _MobileAppState extends State<MobileApp> {
  MobileLanHttp _lan = MobileLanHttp();
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _messages = GlobalKey<ScaffoldMessengerState>();
  bool _confirmLanOnRestore = false;
  bool _confirmingLan = false;
  late final _servers = ServerSessions(widget.sessions);
  bool _changingServer = false;
  late final _injectedApi = widget.api;
  late JellyfinApi _api =
      _injectedApi ?? JellyfinApi(client: _lan, deviceLabel: 'Android');
  late MobileMusicPlayback _music = MobileMusicPlayback(api: _api);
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
    _bindConnection();
    unawaited(_restore());
  }

  void _bindConnection() {
    mobileLanSessions[_api] = _lan;
    _api.onSessionExpired = _onSessionExpired;
    _lan.onTrustRequired = _showLanWarning;
    _lan.onTrustRestored =
        () => _messages.currentState?.hideCurrentMaterialBanner();
  }

  void _disposeConnection(JellyfinApi api, MobileLanHttp transport) {
    api.onSessionExpired = null;
    mobileLanSessions[api] = null;
    if (!identical(api, _injectedApi)) api.dispose();
    // Without injection, the API owns this transport. With injection, the
    // app owns the LAN helper separately and never closes the borrowed client.
    if (_injectedApi != null) transport.close();
  }

  Future<void> _restore({bool approveChangedLan = false}) async {
    try {
      final saved = await _servers.load();
      if (!mounted || saved == null) return;
      _server.text = saved.serverUrl;
      _user.text = saved.username;
      await _restoreTransport(_lan, saved,
          approveChangedLan: approveChangedLan);
      if (!mounted) return;
      saved.restoreOn(_api);
      // Validate and reuse the first authenticated results to avoid loading
      // the same library list twice when the home page is mounted.
      final libraries = await _api.fetchLibraries();
      if (!mounted) return;
      _restoredLibraries = libraries;
      _ready = true;
      if (approveChangedLan && _lan.grant != null) {
        try {
          await _saveCurrentSession();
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

  Future<void> _restoreTransport(MobileLanHttp transport, SavedSession saved,
      {required bool approveChangedLan}) async {
    final target = mobileServer(saved.serverUrl, allowLanHttp: true);
    if (target.scheme == 'https') {
      transport.revoke();
      return;
    }
    final network = saved.lanNetwork, peer = saved.lanPeer;
    if (_injectedApi != null || network == null || peer == null) {
      throw const FormatException('保存的局域网会话未绑定可信网络');
    }
    await transport.authorize(target,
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
    final api = _api;
    final lan = _lan;
    final server = api.baseUrl;
    final token = api.token;
    if (_changingServer ||
        token == null ||
        !await _askLanConfirmation(server) ||
        !mounted ||
        !_ready ||
        _changingServer ||
        !identical(_api, api) ||
        api.token != token) {
      return;
    }
    try {
      await lan.reconfirm();
      if (!mounted ||
          !identical(_api, api) ||
          api.token != token ||
          !_ready ||
          _changingServer) {
        return;
      }
      _messages.currentState?.hideCurrentMaterialBanner();
      await _saveCurrentSession();
    } catch (error) {
      if (!mounted || !_ready) return;
      _showLanWarning();
      _messages.currentState?.showSnackBar(SnackBar(
        content:
            Text(error is FormatException ? error.message : '局域网重连或保存失败，请重试。'),
      ));
    }
  }

  Future<void> _saveCurrentSession() =>
      _servers.activate(_capture(_api, _lan), remember: true);

  SavedSession _capture(JellyfinApi api, MobileLanHttp transport) {
    final grant = transport.grant;
    return captureServerSession(api,
        lanNetwork: grant?.networkId, lanPeer: grant?.peerIp);
  }

  Future<bool> _clearSavedSession() async {
    try {
      await _servers.forgetActive();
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
    if (!mounted || !_ready || _changingServer) return;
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
    if (_busy || _changingServer) return;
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
      await _prepareConnection(_api, _lan, _server.text, _allowLan);
      if (!mounted) return;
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
        await _saveCurrentSession();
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

  Future<void> _prepareConnection(JellyfinApi api, MobileLanHttp transport,
      String address, bool allowLan) async {
    final target = mobileServer(address, allowLanHttp: allowLan);
    // A fresh login must never send the token from a previous connection.
    api.logout();
    if (target.scheme == 'http') {
      if (_injectedApi != null) {
        throw const FormatException('此连接未使用安全局域网传输。');
      }
      await transport.authorize(target);
    } else {
      transport.revoke();
    }
    api.setServer(target.toString());
  }

  Future<void> _signOut() async {
    if (_busy || _changingServer) return;
    setState(() => _busy = true);
    final cleared = await _clearSavedSession();
    if (!mounted) return;
    // Pause and fence background music before removing the authenticated UI.
    unawaited(_music.reset().catchError((Object _) {}));
    _api.logout();
    _lan.revoke();
    _messages.currentState?.clearMaterialBanners();
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      _ready = false;
      _busy = false;
      _allowLan = false;
      _error = cleared ? null : '已在本机退出，但清除保存的登录信息失败。';
    });
  }

  void _browseServers() {
    if (_busy || _changingServer) return;
    unawaited(_navigatorKey.currentState?.push<void>(MaterialPageRoute(
      builder: (_) => ServerLibraryPage(
        servers: _servers.servers,
        activeUrl: _ready ? _servers.activeUrl : null,
        onAdd: () => unawaited(_changeServer()),
        onSelect: (entry) => unawaited(_changeServer(entry)),
      ),
    )));
  }

  Future<void> _changeServer([SavedSession? entry]) async {
    final context = _navigatorKey.currentContext;
    if (context == null || _busy || _changingServer || _restoring) return;
    if (entry != null && _ready && entry.serverUrl == _servers.activeUrl) {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      return;
    }
    _changingServer = true;
    final transport = MobileLanHttp();
    final target =
        _api.newConnection(client: _injectedApi == null ? transport : null);
    var adopted = false;
    try {
      List<JellyfinLibrary>? views;
      if (entry != null) {
        try {
          views = await withServerProgress(context, () async {
            try {
              await _restoreTransport(transport, entry,
                  approveChangedLan: false);
            } on MobileLanReconfirmationRequired {
              if (!await _askLanConfirmation(entry.serverUrl) || !mounted) {
                return null;
              }
              await _restoreTransport(transport, entry,
                  approveChangedLan: true);
            }
            entry.restoreOn(target);
            return target.fetchLibraries();
          });
          if (views == null) return; // The user declined LAN reconfirmation.
        } on JellyfinApiException catch (error) {
          if (!error.isAuthenticationFailure) rethrow;
        }
      }
      if (!mounted || !context.mounted) return;
      if (views == null) {
        final result = await showServerLogin(
          context,
          api: target,
          reconnect: entry,
          offerLan: true,
          mobileLayout: true,
          prepare: (address, allowLan) async {
            try {
              await _prepareConnection(target, transport, address, allowLan);
            } on MobileLanUnavailable catch (error) {
              throw FormatException('$error');
            }
          },
        );
        if (!mounted || result == null) return;
        views = result.libraries;
      }
      final oldApi = _api;
      final oldMusic = _music;
      final oldLan = _lan;
      if (!context.mounted) return;
      final warning = await withServerProgress(context, () async {
        String? warning;
        try {
          await _servers.activate(_capture(target, transport), remember: true);
        } catch (_) {
          warning = '已连接，但未能保存服务器登录信息。';
        }
        if (mounted) {
          try {
            await oldMusic.reset();
          } catch (_) {
            // Keep the verified connection if player shutdown fails.
          }
        }
        return warning;
      });
      if (!mounted) return;
      oldApi.logout();
      _disposeConnection(oldApi, oldLan);
      _messages.currentState?.clearMaterialBanners();
      _server.text = target.baseUrl;
      _user.text = target.username ?? '';
      _password.clear();
      setState(() {
        _api = target;
        _lan = transport;
        _music = MobileMusicPlayback(api: target);
        _restoredLibraries = views;
        _ready = true;
        _allowLan = false;
        _retrySavedSession = false;
        _confirmLanOnRestore = false;
        _error = warning;
      });
      _bindConnection();
      adopted = true;
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      oldMusic.dispose();
    } catch (error) {
      if (mounted) {
        _messages.currentState?.showSnackBar(SnackBar(
          content: Text(error is MobileLanUnavailable
              ? '$error'
              : serverConnectionError(error)),
        ));
      }
    } finally {
      _changingServer = false;
      if (!adopted) {
        target.logout();
        _disposeConnection(target, transport);
      }
      if (mounted && _api.token == null) _onSessionExpired();
    }
  }

  @override
  void dispose() {
    _music.dispose();
    _disposeConnection(_api, _lan);
    _server.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CinemaAppearanceScope(
        child: Builder(builder: _buildApp),
      );

  Widget _buildApp(BuildContext context) {
    final palette = CinemaAppearanceScope.of(context).palette;
    return MaterialApp(
      title: 'Jellyfin Cinema',
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _messages,
      builder: (context, navigator) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: palette.systemBars,
        child: MobileMusicShell(
          navigator: navigator!,
          navigatorKey: _navigatorKey,
          playback: _ready ? _music : null,
        ),
      ),
      debugShowCheckedModeBanner: false,
      theme: palette.theme,
      themeAnimationDuration: Duration.zero,
      home: _restoring
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : _ready
              ? _Library(
                  key: PageStorageKey(_api),
                  api: _api,
                  servers: _servers.servers,
                  activeUrl: _servers.activeUrl,
                  onSelectServer: (entry) => unawaited(_changeServer(entry)),
                  onAddServer: () => unawaited(_changeServer()),
                  music: _music,
                  signOut: _signOut,
                  notice: _error,
                  initialLibraries: _restoredLibraries,
                  playbackBuilder: widget.playbackBuilder,
                )
              : Builder(builder: _login),
    );
  }

  Widget _login(BuildContext context) => Scaffold(
        body: CinemaGlassCanvas(
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.play_circle_outline_rounded,
                          size: 52,
                          color: CinemaGlassPalette.of(context).accent),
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
                            style: TextStyle(
                                color: CinemaGlassPalette.of(context).warning)),
                      ],
                      if (_servers.servers.isNotEmpty)
                        TextButton(
                          onPressed: _busy ? null : _browseServers,
                          child: const Text('选择已添加的服务器'),
                        ),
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
                              : () =>
                                  _signIn(quickConnectContext: loginContext),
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
        ),
      );
}

class _Library extends StatefulWidget {
  const _Library(
      {super.key,
      required this.api,
      required this.servers,
      required this.activeUrl,
      required this.onSelectServer,
      required this.onAddServer,
      required this.music,
      required this.signOut,
      this.notice,
      this.initialLibraries,
      this.playbackBuilder});
  final JellyfinApi api;
  final List<SavedSession> servers;
  final String? activeUrl;
  final ValueChanged<SavedSession> onSelectServer;
  final VoidCallback onAddServer;
  final MobileMusicPlayback music;
  final VoidCallback signOut;
  final String? notice;
  final List<JellyfinLibrary>? initialLibraries;
  final Widget Function(JellyfinApi api, JellyfinItem item)? playbackBuilder;

  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library>
    with SingleTickerProviderStateMixin {
  var _tab = CinemaTab.home;
  final _detailEntry = MobileDetailEntry();
  final _avatarCancellation = Completer<void>();
  Timer? _avatarTimeout;
  late final _avatar = _fetchAvatar();
  late final _tabEnter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _tabEase = _tabEnter.drive(CurveTween(curve: Curves.easeOutCubic));
  late final _homeFade = _tabEase.drive(Tween<double>(begin: .46, end: 1));
  late final _tabFade = _tabEase.drive(Tween<double>(begin: .68, end: 1));
  late final _tabOffset = _tabEase.drive(
    Tween<Offset>(begin: const Offset(0, .012), end: Offset.zero),
  );
  bool _entered = false;

  Future<Uint8List?> _fetchAvatar() async {
    _avatarTimeout = Timer(const Duration(seconds: 6), _cancelAvatar);
    try {
      return await widget.api.fetchCurrentUserAvatar(
        abortTrigger: _avatarCancellation.future,
      );
    } finally {
      _avatarTimeout?.cancel();
    }
  }

  void _cancelAvatar() {
    _avatarTimeout?.cancel();
    if (!_avatarCancellation.isCompleted) _avatarCancellation.complete();
  }

  List<JellyfinLibrary> _libraries = const [];
  String? _viewsError;
  Future<void>? _loadingLibraries;
  late Future<int?> _cacheSizeMiB =
      MobilePlaybackPreferences.loadVideoCacheMiB();

  late final Future<MobileAudioOutput> _savedAudioOutput =
      MobilePlaybackPreferences.loadAudioOutput();
  MobileAudioOutput? _audioOutput;

  late final Future<MobileVideoOutputSettings> _savedVideoOutput =
      MobileVideoOutputSettings.load();
  MobileVideoOutputSettings? _videoOutput;

  Future<void> _showVideoOutputSettings() async {
    final current = _videoOutput ?? await _savedVideoOutput;
    if (!mounted) return;
    final chosen = await pushMobilePage<MobileVideoOutputSettings>(
      context,
      (_) => MobileVideoOutputSettingsPage(initial: current),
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
    final current = await _cacheSizeMiB;
    if (!mounted) return;
    final chosen =
        await MobilePlaybackPreferences.chooseCache(context, current);
    if (!mounted || chosen == null || chosen.sizeMiB == current) return;
    _cacheSizeMiB = Future.value(chosen.sizeMiB);
    final saved =
        await MobilePlaybackPreferences.saveVideoCacheMiB(chosen.sizeMiB);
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
    _detailEntry.cancel();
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
            ),
    )));
  }

  Widget _details(MobileDetailData data) => MobileMediaDetails(
        key: ValueKey(data.item.id),
        api: widget.api,
        item: data.item,
        currentEpisodeId: data.currentEpisodeId,
        initialEpisodes: data.episodes,
        play: _play,
        trial: _hdrLab ? _offerHdr10Trial : null,
      );

  Future<void> _openHomeDetails(JellyfinItem item) => _detailEntry.open(
        context,
        api: widget.api,
        item: item,
        openParentSeries: true,
        show: (data) => unawaited(pushMobileMediaDetails(
          context,
          title: data.item.seriesName ?? data.item.name,
          details: (_) => _details(data),
        )),
      );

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
        await navigator.push<void>(MobileVideoRoute<void>(
          page: (_) => MobileHdrSurfacePage(api: widget.api, item: item),
        ));
      });
    } else {
      await _play(item, hdr10Trial: true);
    }
  }

  Future<void> _play(JellyfinItem item, {bool hdr10Trial = false}) async {
    _detailEntry.cancel();
    final custom = widget.playbackBuilder;
    final cacheSizeMiB = custom == null ? await _cacheSizeMiB : null;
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
        var switchingEpisode = false;
        var decoder = savedDecoder;
        Duration? decoderResume;
        String? decoderMediaSource;
        while (mounted && navigator.mounted) {
          final routeDecoder = decoder;
          var entry = (
            item: target,
            tracks: episodeTracks,
            resume: decoderResume,
            source: decoderMediaSource,
            switching: switchingEpisode,
          );
          final exit = await navigator.push<MobilePlaybackExitResult>(
            MobileVideoRoute<MobilePlaybackExitResult>(
              page: (_) => StatefulBuilder(
                builder: (context, updatePlayer) {
                  final current = entry;
                  return MobileEpisodeHandoff(
                    onSwitch: (result) {
                      final next = result.next;
                      if (hdr10Trial ||
                          next == null ||
                          next.id == current.item.id ||
                          !identical(entry.item, current.item)) {
                        return false;
                      }
                      updatePlayer(() {
                        target = next;
                        entry = (
                          item: next,
                          tracks: result.episodeTracks ??
                              const MobileEpisodeTracks(),
                          resume: null,
                          source: null,
                          switching: true,
                        );
                      });
                      return true;
                    },
                    child: KeyedSubtree(
                      key: ValueKey(current.item.id),
                      child: custom?.call(widget.api, current.item) ??
                          MobileVideoPage(
                            api: widget.api,
                            item: current.item,
                            videoOutput: videoOutput,
                            decoderChoice: routeDecoder,
                            decoderResume: current.resume,
                            decoderMediaSourceId: current.source,
                            videoCacheMiB: cacheSizeMiB,
                            audioOutput: audioOutput,
                            hdr10Trial: hdr10Trial,
                            episodeTracks: current.tracks,
                            switchingEpisode: current.switching,
                            presentation: presentation,
                          ),
                    ),
                  );
                },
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
            switchingEpisode = false;
            continue;
          }
          final next = exit?.next;
          if (!hdr10Trial && next != null && next.id != target.id) {
            episodeTracks = exit?.episodeTracks ?? const MobileEpisodeTracks();
            switchingEpisode = true;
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _detailEntry.cancel();
    if (!_entered) {
      _entered = true;
      _playTabEntrance();
    }
  }

  void _playTabEntrance() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabEnter.value = 1;
    } else {
      _tabEnter.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _cancelAvatar();
    _detailEntry.dispose();
    _tabEnter.dispose();
    _homeScroll.dispose();
    super.dispose();
  }

  void _selectTab(CinemaTab tab) {
    if (tab != _tab) {
      _detailEntry.cancel();
      FocusManager.instance.primaryFocus?.unfocus();
      _playTabEntrance();
      setState(() => _tab = tab);
    } else if (tab == CinemaTab.home && _homeScroll.hasClients) {
      unawaited(_homeScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      ));
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, size) {
          final layout = CinemaBrowseLayout.android(size.biggest);
          final inset = MediaQuery.paddingOf(context);
          return CinemaTabShell(
            layout: layout,
            selected: _tab,
            onSelect: _selectTab,
            dockKey: ValueKey('mobile-cinema-dock-${layout.name}'),
            homeKey: const ValueKey('mobile-home-dock'),
            librariesKey: const ValueKey('mobile-library-more'),
            page: (context, tab) => ClipRect(
              child: FadeTransition(
                key: ValueKey(tab == CinemaTab.home
                    ? 'mobile-home-enter'
                    : 'mobile-tab-enter-${tab.name}'),
                opacity: tab == CinemaTab.home ? _homeFade : _tabFade,
                child: SlideTransition(
                  position: _tabOffset,
                  child: switch (tab) {
                    CinemaTab.home => _homePage(context, layout, inset),
                    CinemaTab.libraries => ServerLibraryPage(
                        servers: widget.servers,
                        activeUrl: widget.activeUrl,
                        onAdd: widget.onAddServer,
                        onSelect: (entry) {
                          if (entry.serverUrl == widget.activeUrl) {
                            _selectTab(CinemaTab.home);
                          } else {
                            widget.onSelectServer(entry);
                          }
                        },
                        embedded: true,
                        compactHeader: true,
                      ),
                    CinemaTab.settings => _settingsPage(),
                    CinemaTab.search => MobileSearchPage(
                        api: widget.api,
                        details: _details,
                        embedded: true,
                        active: _tab == CinemaTab.search,
                      ),
                  },
                ),
              ),
            ),
          );
        },
      );

  Widget _homePage(
    BuildContext context,
    CinemaBrowseLayout layout,
    EdgeInsets inset,
  ) {
    final headerTop = inset.top + 6;
    final palette = CinemaGlassPalette.of(context);
    return CinemaHomeAtmosphere(
      child: SafeArea(
        top: false,
        bottom: false,
        child: Stack(
          children: [
            Positioned.fill(
              child: _detailEntry.withProgress(
                _home(layout, headerTop + MobileServerAvatar.size + 4),
                top: headerTop + MobileServerAvatar.size + 4,
              ),
            ),
            if (inset.bottom > 0)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: inset.bottom,
                child: IgnorePointer(
                  child: ColoredBox(color: palette.canvas),
                ),
              ),
            Positioned(
              left: layout.inset - MobileServerAvatar.glassInset,
              top: headerTop,
              child: ServerSwitcher(
                currentName: widget.api.serverName ??
                    Uri.tryParse(widget.api.baseUrl)?.host ??
                    'Jellyfin',
                activeUrl: widget.activeUrl,
                servers: widget.servers,
                onSelect: widget.onSelectServer,
                onManage: () => _selectTab(CinemaTab.libraries),
                avatar: MobileServerAvatar(image: _avatar),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingsPage() => MobileMenuPage(
        embedded: true,
        title: '设置',
        children: [
          const CinemaSettingsGroup(children: [CinemaAppearanceTile()]),
          CinemaSettingsGroup(children: [
            for (final (label, icon, color, open) in [
              (
                '视频输出设置',
                Icons.tv_outlined,
                const Color(0xFF4165CF),
                _showVideoOutputSettings
              ),
              (
                '视频缓存',
                Icons.storage_outlined,
                const Color(0xFF087E54),
                _showVideoCachePreferences
              ),
              (
                '高级音频',
                Icons.volume_up_outlined,
                const Color(0xFF7650AD),
                _showAdvancedAudio
              ),
            ])
              ListTile(
                leading: CinemaSettingsGlyph(icon, color),
                title: Text(label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: open,
              ),
          ]),
          CinemaSettingsGroup(children: [
            ListTile(
              leading: const CinemaSettingsGlyph(
                  Icons.logout_rounded, Color(0xFFBA364B)),
              title: const Text('退出登录'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _confirmSignOut,
            ),
          ]),
        ],
      );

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
            details: _openHomeDetails,
            openLibrary: _openLibrary,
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
  });

  final JellyfinApi api;
  final JellyfinLibrary library;
  final MobileDetailsBuilder details;

  @override
  State<_VideoLibraryPage> createState() => _VideoLibraryPageState();
}

class _VideoLibraryPageState extends State<_VideoLibraryPage> {
  final _detailEntry = MobileDetailEntry();
  MobileDetailData? _selected;

  void _open(JellyfinItem item) => unawaited(_detailEntry.open(
        context,
        api: widget.api,
        item: item,
        show: (data) {
          if (CinemaBrowseLayout.androidUsesDetailPane(
              MediaQuery.sizeOf(context))) {
            setState(() => _selected = data);
          } else {
            unawaited(pushMobileMediaDetails(
              context,
              title: data.item.seriesName ?? data.item.name,
              details: (_) => widget.details(data),
            ));
          }
        },
      ));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _detailEntry.cancel();
  }

  @override
  void dispose() {
    _detailEntry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: cinemaPageBar(
          context,
          widget.library.name,
          actions: [
            IconButton(
              tooltip: '搜索此媒体库',
              icon: const Icon(Icons.search_rounded),
              onPressed: () {
                _detailEntry.cancel();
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
                    child: _detailEntry.withProgress(
                      MobileCatalog(
                        api: widget.api,
                        library: widget.library,
                        layout: CinemaBrowseLayout.android(window),
                        onOpen: _open,
                      ),
                    ),
                  ),
                  if (selected != null)
                    SizedBox(
                      width: size.maxWidth * .37,
                      child: Material(
                        color: CinemaGlassPalette.of(context).surface,
                        child: Column(
                          children: [
                            Align(
                              alignment: Alignment.centerRight,
                              child: IconButton(
                                tooltip: '关闭详情',
                                onPressed: () {
                                  _detailEntry.cancel();
                                  setState(() => _selected = null);
                                },
                                icon: const Icon(Icons.close),
                              ),
                            ),
                            Expanded(
                              child: MobileInlineMediaDetails(
                                key: ObjectKey(selected),
                                child: widget.details(selected),
                              ),
                            ),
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

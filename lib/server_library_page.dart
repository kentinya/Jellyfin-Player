import 'dart:async';

import 'package:flutter/material.dart';

import 'cinema_appearance.dart';
import 'cinema_glass.dart';
import 'jellyfin_api.dart';
import 'quick_connect_dialog.dart';
import 'session_store.dart';

String serverLabel(SavedSession session) =>
    session.serverName?.trim().isNotEmpty == true
        ? session.serverName!
        : Uri.tryParse(session.serverUrl)?.host ?? 'Jellyfin';

class ServerSwitcher extends StatelessWidget {
  const ServerSwitcher({
    super.key,
    required this.currentName,
    required this.activeUrl,
    required this.servers,
    required this.onSelect,
    required this.onManage,
    this.avatar,
    this.tooltip,
  });

  final String currentName;
  final String? activeUrl;
  final List<SavedSession> servers;
  final ValueChanged<SavedSession> onSelect;
  final VoidCallback onManage;
  final Widget? avatar;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final button = PopupMenuButton<String>(
      tooltip: tooltip ?? '切换 Jellyfin 服务器',
      splashRadius: 24,
      offset: Offset(0, avatar == null ? 6 : 3),
      position: PopupMenuPosition.under,
      color: palette.surface.withValues(
          alpha: avatar != null && !MediaQuery.highContrastOf(context)
              ? .88
              : .96),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: palette.edge),
      ),
      onSelected: (address) {
        if (address.isEmpty) {
          onManage();
        } else {
          onSelect(servers.firstWhere((server) => server.serverUrl == address));
        }
      },
      itemBuilder: (_) => [
        for (final server in servers)
          PopupMenuItem(
            value: server.serverUrl,
            enabled: server.serverUrl != activeUrl,
            child: Row(children: [
              Icon(server.serverUrl == activeUrl
                  ? Icons.check_circle_outline
                  : Icons.dns_outlined),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(serverLabel(server),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(server.serverUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ]),
          ),
        if (servers.isNotEmpty) const PopupMenuDivider(),
        const PopupMenuItem(value: '', child: Text('管理资源库')),
      ],
      child: avatar != null
          ? Semantics(label: currentName, child: avatar)
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 11, 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.dns_rounded, size: 19, color: palette.accent),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(currentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.foreground,
                        fontWeight: FontWeight.w600,
                      )),
                ),
                const SizedBox(width: 4),
                Icon(Icons.expand_more_rounded, size: 16, color: palette.muted),
              ]),
            ),
    );
    return avatar != null
        ? button
        : CinemaGlassPane(radius: 30, blur: true, child: button);
  }
}

class ServerLibraryPage extends StatelessWidget {
  const ServerLibraryPage({
    super.key,
    required this.servers,
    required this.activeUrl,
    required this.onAdd,
    required this.onSelect,
    this.embedded = false,
    this.compactHeader = false,
    this.desktopLayout = false,
  });

  final List<SavedSession> servers;
  final String? activeUrl;
  final VoidCallback onAdd;
  final ValueChanged<SavedSession> onSelect;
  final bool embedded, compactHeader, desktopLayout;

  @override
  Widget build(BuildContext context) => CinemaThemed(
        child: Builder(builder: (context) {
          final palette = CinemaGlassPalette.of(context);
          return Scaffold(
            appBar: cinemaPageBar(
              context,
              '资源库',
              embedded: embedded,
              compact: compactHeader,
              actions: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 14),
                  child: compactHeader
                      ? IconButton(
                          tooltip: '添加 Jellyfin 服务器',
                          color: palette.foreground,
                          padding: EdgeInsets.zero,
                          onPressed: onAdd,
                          icon: const CinemaGlassPane(
                            radius: 20,
                            shadow: false,
                            opacity: .10,
                            child: SizedBox.square(
                              dimension: 40,
                              child: Center(child: Icon(Icons.add_rounded)),
                            ),
                          ),
                        )
                      : CinemaGlassPane(
                          radius: 24,
                          child: IconButton(
                            tooltip: '添加 Jellyfin 服务器',
                            color: palette.foreground,
                            onPressed: onAdd,
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ),
                ),
              ],
            ),
            body: CinemaGlassCanvas(
              child: SafeArea(
                top: false,
                bottom: servers.isEmpty,
                child: servers.isEmpty
                    ? Center(
                        child: Text('还没有服务器，点右上角的加号添加。',
                            style: TextStyle(color: palette.muted)),
                      )
                    : Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                              maxWidth: desktopLayout ? 760 : 960),
                          child: GridView.builder(
                            primary: embedded ? false : null,
                            padding: EdgeInsets.fromLTRB(16, 8, 16,
                                16 + MediaQuery.paddingOf(context).bottom),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: desktopLayout ? 16 : 12,
                              mainAxisSpacing: desktopLayout ? 16 : 12,
                              mainAxisExtent: (desktopLayout ? 76 : 58) +
                                  MediaQuery.textScalerOf(context).scale(68),
                            ),
                            itemCount: servers.length,
                            itemBuilder: (context, index) =>
                                _card(context, servers[index]),
                          ),
                        ),
                      ),
              ),
            ),
          );
        }),
      );

  Widget _card(BuildContext context, SavedSession server) {
    final current = activeUrl == server.serverUrl;
    final palette = CinemaGlassPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Semantics(
      selected: current,
      child: Material(
        key: ValueKey('server-card-${server.serverUrl}'),
        color: palette.surface,
        borderRadius: BorderRadius.circular(17),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(.97, -.76),
              radius: 1.05,
              colors: [
                Color.lerp(palette.surface, palette.accent,
                    current ? .19 : (palette.isDark ? .095 : .045))!,
                palette.surface,
              ],
            ),
          ),
          child: InkWell(
            onTap: () => onSelect(server),
            child: Padding(
              padding: EdgeInsets.all(desktopLayout ? 16 : 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(serverLabel(server),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: palette.foreground,
                              height: 1.14,
                            )),
                      ),
                      const SizedBox(width: 5),
                      Icon(Icons.storage_rounded,
                          color: current ? palette.accent : palette.muted,
                          size: 27),
                    ],
                  ),
                  const Spacer(),
                  Tooltip(
                    message: server.serverUrl,
                    child: Text(server.serverUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: palette.muted)),
                  ),
                  const SizedBox(height: 4),
                  Row(children: [
                    if (current) ...[
                      Icon(Icons.check_circle_rounded,
                          color: palette.accent, size: 13),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(current ? '当前服务器' : server.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall?.copyWith(
                            color: current ? palette.accent : palette.muted,
                          )),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef ServerLoginResult = ({List<JellyfinLibrary> libraries, bool remember});

Future<ServerLoginResult?> showServerLogin(
  BuildContext context, {
  required JellyfinApi api,
  required Future<void> Function(String address, bool allowLan) prepare,
  SavedSession? reconnect,
  bool offerLan = false,
  bool offerRemember = false,
  bool rememberByDefault = true,
  bool mobileLayout = false,
}) {
  final dialog = CinemaThemed(
    child: _ServerLoginDialog(
      api: api,
      prepare: prepare,
      reconnect: reconnect,
      offerLan: offerLan,
      offerRemember: offerRemember,
      rememberByDefault: rememberByDefault,
      mobileLayout: mobileLayout,
    ),
  );
  if (mobileLayout) {
    return showDialog<ServerLoginResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => dialog,
    );
  }

  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Navigator.of(context, rootNavigator: true).push(
    RawDialogRoute<ServerLoginResult>(
      barrierDismissible: false,
      barrierColor: Colors.black54,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 235),
      pageBuilder: (_, __, ___) => SafeArea(child: dialog),
      transitionBuilder: (_, animation, __, child) => ScaleTransition(
        key: const ValueKey('desktop-server-login-expand'),
        scale: animation.drive(
          Tween(begin: .78, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOutCubic)),
        ),
        child: child,
      ),
    ),
  );
}

class _ServerLoginDialog extends StatefulWidget {
  const _ServerLoginDialog({
    required this.api,
    required this.prepare,
    required this.reconnect,
    required this.offerLan,
    required this.offerRemember,
    required this.rememberByDefault,
    required this.mobileLayout,
  });

  final JellyfinApi api;
  final Future<void> Function(String address, bool allowLan) prepare;
  final SavedSession? reconnect;
  final bool offerLan, offerRemember, rememberByDefault, mobileLayout;

  @override
  State<_ServerLoginDialog> createState() => _ServerLoginDialogState();
}

class _ServerLoginDialogState extends State<_ServerLoginDialog> {
  late final _address =
      TextEditingController(text: widget.reconnect?.serverUrl);
  late final _user = TextEditingController(text: widget.reconnect?.username);
  final _password = TextEditingController();
  bool _busy = false, _allowLan = false;
  late bool _remember = widget.rememberByDefault;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect({bool quick = false}) async {
    if (_busy) return;
    if (!quick && (_user.text.trim().isEmpty || _password.text.isEmpty)) {
      setState(() => _error = '请输入 Jellyfin 账号和密码。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.api.logout();
      await widget.prepare(_address.text, _allowLan);
      if (!mounted) return;
      if (quick) {
        final credentials = await showDialog<QuickConnectCredentials>(
          context: context,
          barrierDismissible: false,
          builder: (_) => QuickConnectDialog(api: widget.api),
        );
        if (!mounted || credentials == null) return;
        widget.api.acceptQuickConnect(credentials);
      } else {
        await widget.api.login(_user.text.trim(), _password.text);
      }
      final libraries = await widget.api.fetchLibraries();
      if (mounted) {
        Navigator.pop(context, (libraries: libraries, remember: _remember));
      }
    } catch (error) {
      if (mounted) _error = serverConnectionError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _field(String label) => InputDecoration(
        labelText: label,
        contentPadding: EdgeInsets.symmetric(
            horizontal: 16, vertical: widget.mobileLayout ? 17 : 16),
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: CinemaGlassDialog(
          spaciousForm: true,
          formWidth: widget.mobileLayout ? null : 424,
          title:
              Text(widget.reconnect == null ? '添加 Jellyfin 服务器' : '重新登录此服务器'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.reconnect != null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('此服务器的登录已失效，请重新登录。'),
                ),
              TextField(
                controller: _address,
                enabled: !_busy,
                readOnly: widget.reconnect != null,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onChanged: (_) => setState(() => _allowLan = false),
                decoration: _field('服务器地址'),
              ),
              const SizedBox(height: 14),
              if (widget.offerLan &&
                  _address.text.trim().toLowerCase().startsWith('http://'))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _allowLan,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _allowLan = value == true),
                  title: const Text('信任此局域网 HTTP 地址'),
                  subtitle: const Text('HTTP 不加密，只在可信局域网使用。'),
                ),
              TextField(
                controller: _user,
                enabled: !_busy,
                autocorrect: false,
                decoration: _field('账号'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                decoration: _field('密码'),
                onSubmitted: (_) => unawaited(_connect()),
              ),
              if (!widget.mobileLayout && widget.offerRemember)
                const SizedBox(height: 6),
              if (widget.offerRemember)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _remember,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _remember = value == true),
                  title: const Text('记住登录'),
                ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              if (_busy)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: const LinearProgressIndicator(),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('取消')),
            TextButton(
                onPressed: _busy ? null : () => _connect(quick: true),
                child: const Text('快速连接')),
            FilledButton(
                onPressed: _busy ? null : _connect, child: const Text('登录')),
          ],
        ),
      );
}

String serverConnectionError(Object error) => switch (error) {
      JellyfinApiException(:final message) => message,
      FormatException(:final message) => message,
      _ => '连接失败，请检查 Jellyfin 服务和网络。',
    };

/// Block interaction with the old home only while probing a saved server.
/// Keep its session alive if the target is unavailable or the user cancels.
Future<T> withServerProgress<T>(
    BuildContext context, Future<T> Function() operation) async {
  final navigator = Navigator.of(context);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const CinemaThemed(
      child: PopScope(
        canPop: false,
        child: CinemaGlassDialog(
          title: Text('正在连接服务器…'),
          content: LinearProgressIndicator(),
          actions: [],
        ),
      ),
    ),
  );
  unawaited(navigator.push(route));
  try {
    return await operation();
  } finally {
    if (navigator.mounted && route.isActive) navigator.removeRoute(route);
  }
}

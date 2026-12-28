import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores a Jellyfin token in OS-protected storage (Windows plugin uses the
/// platform's protected key material). Never store account passwords.
class SavedSession {
  final String serverUrl, userId, username, token;
  final String? serverName, lanNetwork, lanPeer;
  const SavedSession({
    required this.serverUrl,
    required this.userId,
    required this.username,
    required this.token,
    this.serverName,
    this.lanNetwork,
    this.lanPeer,
  });
}

abstract class SessionStore {
  Future<SavedSession?> load();
  Future<void> save(SavedSession session);

  /// Forgets the active saved session, if any, without removing other saved
  /// server sessions or selecting a replacement. Afterward, [load] returns
  /// `null` until another session is made active.
  ///
  /// This does not guarantee deletion of the underlying storage record.
  Future<void> clear();
}

/// The address identifies a server; reconnecting the same address replaces
/// its account instead of adding a duplicate.
class SavedServers {
  SavedServers(Iterable<SavedSession> servers, this.activeUrl)
      : servers = List.unmodifiable(servers);

  final List<SavedSession> servers;
  final String? activeUrl;

  SavedSession? get active =>
      servers.where((server) => server.serverUrl == activeUrl).firstOrNull;
}

abstract class ServerSessionStore implements SessionStore {
  Future<SavedServers> loadServers();
  Future<void> saveServers(SavedServers value);
}

class SecureSessionStore implements ServerSessionStore {
  final FlutterSecureStorage storage;
  const SecureSessionStore({this.storage = const FlutterSecureStorage()});

  static const _deviceIdKey = 'jf_device_id';
  static const _serversKey = 'jf_servers_v1';
  static const _lanSessionKey = 'jf_lan_session_v1';
  static const _legacyKeys = [
    _lanSessionKey,
    'jf_server',
    'jf_user_id',
    'jf_username',
    'jf_token',
  ];

  /// One ID per installation profile, independent of the remembered account.
  Future<String> loadOrCreateDeviceId() async {
    final existing = await storage.read(key: _deviceIdKey);
    if (existing != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(existing)) {
      return existing;
    }
    final random = Random.secure();
    final deviceId = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await storage.write(key: _deviceIdKey, value: deviceId);
    return deviceId;
  }

  @override
  Future<SavedSession?> load() async => (await loadServers()).active;

  @override
  Future<SavedServers> loadServers() async {
    final data = await storage.readAll();
    if (data[_serversKey] case final record?) {
      final map = _decode(record);
      final servers = <String, SavedSession>{};
      if (map?['servers'] case final List<dynamic> entries) {
        for (final entry in entries) {
          if (_read(entry) case final session?) {
            servers[session.serverUrl] = session;
          }
        }
      }
      final active = map?['active'];
      return SavedServers(servers.values, active is String ? active : null);
    }

    // Read the old format without destroying it until the new record is
    // successfully written. A LAN record takes precedence over the old keys.
    final legacy = data[_lanSessionKey];
    final saved = legacy != null
        ? _read(_decode(legacy), requireLan: true)
        : _read({
            'server': data['jf_server'],
            'user': data['jf_user_id'],
            'name': data['jf_username'],
            'token': data['jf_token'],
          });
    return SavedServers([if (saved != null) saved], saved?.serverUrl);
  }

  static Map<String, dynamic>? _decode(String value) {
    try {
      final json = jsonDecode(value);
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }

  static SavedSession? _read(Object? data, {bool requireLan = false}) {
    if (data is! Map<String, dynamic> ||
        data['server'] is! String ||
        data['user'] is! String ||
        data['name'] is! String ||
        data['token'] is! String) {
      return null;
    }
    final session = SavedSession(
      serverUrl: data['server'] as String,
      userId: data['user'] as String,
      username: data['name'] as String,
      token: data['token'] as String,
      serverName: data['label'] is String ? data['label'] as String : null,
      lanNetwork: data['network'] is String ? data['network'] as String : null,
      lanPeer: data['peer'] is String ? data['peer'] as String : null,
    );
    return _valid(session, requireLan: requireLan) ? session : null;
  }

  static bool _valid(SavedSession session, {bool requireLan = false}) {
    final uri = Uri.tryParse(session.serverUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        session.userId.isEmpty ||
        session.token.isEmpty) {
      return false;
    }
    if (requireLan || session.lanNetwork != null || session.lanPeer != null) {
      return uri.scheme == 'http' &&
          session.lanNetwork?.isNotEmpty == true &&
          session.lanPeer?.isNotEmpty == true;
    }
    return true;
  }

  @override
  Future<void> saveServers(SavedServers value) async {
    if (value.servers.any((session) => !_valid(session))) {
      throw ArgumentError('服务器会话不完整或缺少可信局域网绑定');
    }
    final data = await storage.readAll();
    // The active address, token and LAN grant change together. An empty record
    // is also authoritative, so an interrupted migration cannot restore it.
    await storage.write(
      key: _serversKey,
      value: jsonEncode({
        'active': value.active?.serverUrl,
        'servers': [
          for (final session in value.servers)
            {
              'server': session.serverUrl,
              'user': session.userId,
              'name': session.username,
              'token': session.token,
              if (session.serverName != null) 'label': session.serverName,
              if (session.lanNetwork != null) 'network': session.lanNetwork,
              if (session.lanPeer != null) 'peer': session.lanPeer,
            },
        ],
      }),
    );
    for (final key in _legacyKeys) {
      if (data.containsKey(key)) await storage.delete(key: key);
    }
  }

  @override
  Future<void> save(SavedSession session) async {
    final saved = await loadServers();
    final servers = {for (final entry in saved.servers) entry.serverUrl: entry};
    servers[session.serverUrl] = session;
    await saveServers(SavedServers(servers.values, session.serverUrl));
  }

  @override
  Future<void> clear() async {
    final saved = await loadServers();
    await saveServers(SavedServers(
        saved.servers.where((entry) => entry.serverUrl != saved.activeUrl),
        null));
  }
}

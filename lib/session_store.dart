import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores a Jellyfin token in OS-protected storage (Windows plugin uses the
/// platform's protected key material). Never store account passwords.
class SavedSession {
  final String serverUrl, userId, username, token;
  final String? lanNetwork, lanPeer;
  const SavedSession({
    required this.serverUrl,
    required this.userId,
    required this.username,
    required this.token,
    this.lanNetwork,
    this.lanPeer,
  });
}

abstract class SessionStore {
  Future<SavedSession?> load();
  Future<void> save(SavedSession session);
  Future<void> clear();
}

class SecureSessionStore implements SessionStore {
  final FlutterSecureStorage storage;
  const SecureSessionStore({this.storage = const FlutterSecureStorage()});

  static const _deviceIdKey = 'jf_device_id';
  static const _lanSessionKey = 'jf_lan_session_v1';
  static const _legacyKeys = [
    'jf_server',
    'jf_user_id',
    'jf_username',
    'jf_token'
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
  Future<SavedSession?> load() async {
    final data = await storage.readAll();
    if (data[_lanSessionKey] case final record?) {
      try {
        final map = jsonDecode(record) as Map<String, dynamic>;
        final session = SavedSession(
          serverUrl: map['server'] as String,
          userId: map['user'] as String,
          username: map['name'] as String,
          token: map['token'] as String,
          lanNetwork: map['network'] as String,
          lanPeer: map['peer'] as String,
        );
        if (Uri.tryParse(session.serverUrl)?.scheme != 'http' ||
            session.userId.isEmpty ||
            session.token.isEmpty ||
            session.lanPeer!.isEmpty ||
            session.lanNetwork!.isEmpty) {
          return null;
        }
        return session;
      } on FormatException {
        return null;
      } on TypeError {
        return null;
      }
    }
    final server = data['jf_server'];
    final userId = data['jf_user_id'];
    final username = data['jf_username'];
    final token = data['jf_token'];
    if (server == null ||
        userId == null ||
        username == null ||
        token == null ||
        server.isEmpty ||
        userId.isEmpty ||
        token.isEmpty) {
      return null;
    }
    return SavedSession(
      serverUrl: server,
      userId: userId,
      username: username,
      token: token,
    );
  }

  @override
  Future<void> save(SavedSession session) async {
    if (session.lanNetwork != null || session.lanPeer != null) {
      if (Uri.tryParse(session.serverUrl)?.scheme != 'http' ||
          session.lanNetwork?.isNotEmpty != true ||
          session.lanPeer?.isNotEmpty != true) {
        throw ArgumentError('局域网会话缺少受信任的绑定');
      }
      // Never pair a new token with an old network id on a partial write.
      for (final key in _legacyKeys) {
        await storage.delete(key: key);
      }
      await storage.write(
          key: _lanSessionKey,
          value: jsonEncode({
            'server': session.serverUrl,
            'user': session.userId,
            'name': session.username,
            'token': session.token,
            'network': session.lanNetwork,
            'peer': session.lanPeer,
          }));
      return;
    }
    await storage.delete(key: _lanSessionKey);
    await storage.write(key: 'jf_server', value: session.serverUrl);
    await storage.write(key: 'jf_user_id', value: session.userId);
    await storage.write(key: 'jf_username', value: session.username);
    await storage.write(key: 'jf_token', value: session.token);
  }

  @override
  Future<void> clear() async {
    for (final key in [_lanSessionKey, ..._legacyKeys]) {
      await storage.delete(key: key);
    }
  }
}

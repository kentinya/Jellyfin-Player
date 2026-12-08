import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores a Jellyfin token in OS-protected storage (Windows plugin uses the
/// platform's protected key material). Never store account passwords.
class SavedSession {
  final String serverUrl, userId, username, token;
  const SavedSession({required this.serverUrl, required this.userId,
    required this.username, required this.token});
}

abstract class SessionStore {
  Future<SavedSession?> load();
  Future<void> save(SavedSession session);
  Future<void> clear();
}

class SecureSessionStore implements SessionStore {
  final FlutterSecureStorage storage;
  const SecureSessionStore({this.storage = const FlutterSecureStorage()});

  @override
  Future<SavedSession?> load() async {
    final data = await storage.readAll();
    final server = data['jf_server'];
    final userId = data['jf_user_id'];
    final username = data['jf_username'];
    final token = data['jf_token'];
    if (server == null || userId == null || username == null || token == null ||
        server.isEmpty || userId.isEmpty || token.isEmpty) {
      return null;
    }
    return SavedSession(serverUrl: server, userId: userId, username: username, token: token);
  }

  @override
  Future<void> save(SavedSession session) async {
    await storage.write(key: 'jf_server', value: session.serverUrl);
    await storage.write(key: 'jf_user_id', value: session.userId);
    await storage.write(key: 'jf_username', value: session.username);
    await storage.write(key: 'jf_token', value: session.token);
  }

  @override
  Future<void> clear() async {
    for (final key in ['jf_server', 'jf_user_id', 'jf_username', 'jf_token']) {
      await storage.delete(key: key);
    }
  }
}

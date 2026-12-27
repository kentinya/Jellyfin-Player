import 'jellyfin_api.dart';
import 'session_store.dart';

/// Per-app registry of servers. Only remembered sessions survive a restart.
class ServerSessions {
  ServerSessions(this.store);

  final SessionStore store;
  final _available = <String, SavedSession>{};
  final _remembered = <String, SavedSession>{};
  String? _activeUrl;
  bool _loaded = false;
  Future<void> _pendingWrite = Future<void>.value();

  List<SavedSession> get servers => List.unmodifiable(_available.values);
  String? get activeUrl => _activeUrl;

  Future<SavedSession?> load() async {
    if (!_loaded) {
      final source = store;
      final SavedServers saved;
      if (source is ServerSessionStore) {
        saved = await source.loadServers();
      } else {
        final legacy = await source.load();
        saved = SavedServers([if (legacy != null) legacy], legacy?.serverUrl);
      }
      for (final server in saved.servers) {
        _available[server.serverUrl] = _remembered[server.serverUrl] = server;
      }
      _activeUrl = saved.active?.serverUrl;
      _loaded = true;
    }
    return _available[_activeUrl];
  }

  bool isRemembered(SavedSession server) =>
      _remembered.containsKey(server.serverUrl);

  Future<void> activate(SavedSession server, {required bool remember}) async {
    // Do not replace an unread registry when secure storage is temporarily
    // unavailable. Keep the verified login usable in memory in this case.
    if (!_loaded) {
      try {
        await load();
      } catch (_) {
        _activeUrl = server.serverUrl;
        _available[server.serverUrl] = server;
        rethrow;
      }
    }
    _activeUrl = server.serverUrl;
    _available[server.serverUrl] = server;
    if (remember) {
      _remembered[server.serverUrl] = server;
    } else {
      _remembered.remove(server.serverUrl);
    }
    return _persist();
  }

  Future<void> forgetActive() {
    final address = _activeUrl;
    _activeUrl = null;
    _available.remove(address);
    _remembered.remove(address);
    return _loaded ? _persist() : Future<void>.value();
  }

  Future<void> _persist() {
    final saved = SavedServers(_remembered.values, _activeUrl);
    final write = _pendingWrite.then((_) async {
      final source = store;
      if (source is ServerSessionStore) {
        await source.saveServers(saved);
      } else if (saved.active case final session?) {
        await source.save(session);
      } else {
        await source.clear();
      }
    });
    _pendingWrite = write.catchError((Object _) {});
    return write;
  }
}

extension RestoreServerSession on SavedSession {
  void restoreOn(JellyfinApi api) => api.restoreSession(
        serverUrl: serverUrl,
        savedToken: token,
        savedUserId: userId,
        savedUsername: username,
        savedServerName: serverName,
      );
}

SavedSession captureServerSession(JellyfinApi api,
        {String? lanNetwork, String? lanPeer}) =>
    SavedSession(
      serverUrl: api.baseUrl,
      token: api.token!,
      userId: api.userId!,
      username: api.username ?? '',
      serverName: api.serverName,
      lanNetwork: lanNetwork,
      lanPeer: lanPeer,
    );

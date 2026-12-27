import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/session_store.dart';

void main() {
  test('LAN token and approved peer are stored and cleared together', () async {
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    const first = SecureSessionStore();
    await first.save(
      const SavedSession(
        serverUrl: 'http://media.local:8096/jellyfin',
        userId: 'viewer',
        username: 'music',
        token: 'lan-key',
        lanNetwork: 'boot:4:50',
        lanPeer: '192.168.10.44',
      ),
    );
    const restarted = SecureSessionStore();
    final restored = (await restarted.load())!;
    expect(restored.token, 'lan-key');
    expect(restored.lanNetwork, 'boot:4:50');
    expect(restored.lanPeer, '192.168.10.44');
    await restarted.clear();
    expect(await first.load(), isNull);
  });

  test(
    'HTTPS replaces a remembered LAN grant without carrying it forward',
    () async {
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
      const store = SecureSessionStore();
      await store.save(
        const SavedSession(
          serverUrl: 'http://media.local:8096',
          userId: 'x',
          username: 'name',
          token: 'cleartext',
          lanNetwork: 'boot:8:50',
          lanPeer: '192.168.1.1',
        ),
      );
      await store.save(
        const SavedSession(
          serverUrl: 'https://example.test',
          userId: 'y',
          username: 'name',
          token: 'secure',
        ),
      );
      final read = (await store.load())!;
      expect(read.token, 'secure');
      expect(read.lanNetwork, isNull);
      expect(read.lanPeer, isNull);

      // Activating and signing out of HTTPS leaves the other LAN server and
      // its original network binding intact.
      await store.clear();
      final sessions = await store.loadServers();
      expect(sessions.active, isNull);
      expect(sessions.servers.single.token, 'cleartext');
      expect(sessions.servers.single.lanNetwork, 'boot:8:50');
      expect(sessions.servers.single.lanPeer, '192.168.1.1');
    },
  );
}

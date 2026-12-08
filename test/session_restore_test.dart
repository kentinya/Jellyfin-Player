import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('restores fields without a password', () {
    final api = JellyfinApi(deviceId: 'test-device');
    addTearDown(api.dispose);
    api.restoreSession(serverUrl: 'https://example.com/jellyfin',
      savedToken: 'token', savedUserId: 'user', savedUsername: 'alice');
    expect(api.userId, 'user');
    expect(api.username, 'alice');
    expect(api.endpoint('Users/user/Items').path, '/jellyfin/Users/user/Items');
    expect(api.headers['Authorization'], contains('Token="token"'));
    expect(api.headers.containsKey('X-Emby-Token'), isFalse);
    expect(api.headers.containsKey('X-Emby-Authorization'), isFalse);
    api.logout();
    expect(api.headers['Authorization'], isNot(contains('Token=')));
  });
}

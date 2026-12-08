import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('JellyfinApi exposes modern MediaBrowser client identity', () {
    final api = JellyfinApi(deviceId: 'widget-smoke-test');
    addTearDown(api.dispose);

    expect(api.headers['Authorization'],
        contains('Client="Jellyfin Cinema"'));
    expect(api.headers['Authorization'],
        contains('DeviceId="widget-smoke-test"'));
  });
}

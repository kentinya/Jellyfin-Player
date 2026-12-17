import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_music_network_source.dart';

void main() {
  test('remote streaming uses HTTP(S), including local network servers', () {
    for (final url in [
      'https://jellyfin.example/audio/track',
      'http://192.168.10.9:8096/audio/track',
      'https://[fd00::1234]:8096/audio/track',
    ]) {
      expect(isRemoteMusicStream(Uri.parse(url)), isTrue, reason: url);
    }
  });

  test('ordinary file and loopback sources do not use Wi-Fi', () {
    for (final url in [
      'file:///storage/track.flac',
      'content://internal/music/track',
      'http://localhost:3000/music',
      'http://127.23.1.1:3000/music',
      'http://[::1]:3000/music',
      'http://[::ffff:127.0.0.1]:3000/music',
      'http://[::]:3000/music',
    ]) {
      expect(isRemoteMusicStream(Uri.parse(url)), isFalse, reason: url);
    }
  });

  test('trusted network relay is distinct from ordinary local HTTP', () {
    final relay = Uri.parse('http://127.0.0.1:12345/opaque');
    expect(isRemoteMusicStream(relay), isFalse);
    expect(isRemoteMusicStream(relay, trustedRelay: true), isTrue);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:jellyfin_cinema_mobile/mobile_lan_http.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('only explicit private dotted IPv4 HTTP is eligible', () {
    for (final host in [
      '10.0.0.8',
      '172.16.0.1',
      '172.31.0.5',
      '192.168.3.8'
    ]) {
      final url = 'http://$host:8096/jellyfin';
      expect(() => mobileServer(url), throwsFormatException);
      expect(mobileServer(url, allowLanHttp: true).host, host);
    }
    for (final invalid in [
      'http://example.test',
      'http://media.local',
      'http://100.64.0.2',
      'http://172.15.0.1',
      'http://172.32.0.1',
      'http://127.0.0.1',
      'http://169.254.1.2',
      'http://[::1]',
      'http://[fd00::1]',
      'http://192.168.01.2',
      'http://192.168.1.2.',
      'http://192.168.1.2:70000',
      'http://192.168.1.2:0',
      'http://user@192.168.1.2',
      'http://@192.168.1.2',
      'http://192.168.1.2/jf?x=1',
      'http://192.168.1.2/#x',
    ]) {
      expect(() => mobileServer(invalid, allowLanHttp: true),
          throwsFormatException,
          reason: invalid);
    }
    expect(mobileServer('https://example.test/jf').scheme, 'https');
  });

  test('real HTTP login and relay range stay on the one approved origin',
      () async {
    final external = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <(String, String?, String?)>[];
    var externalHits = 0;
    var network = 'wifi-1';
    external.listen((request) async {
      externalHits++;
      await request.response.close();
    });
    server.listen((request) async {
      final path = request.uri.path;
      received.add((
        path,
        request.headers.value(HttpHeaders.authorizationHeader),
        request.headers.value(HttpHeaders.rangeHeader)
      ));
      if (path.endsWith('AuthenticateByName')) {
        final body = await utf8.decoder.bind(request).join();
        expect(jsonDecode(body), {'Username': 'viewer', 'Pw': 'example'});
        request.response
            .write('{"AccessToken":"local-only","User":{"Id":"viewer"}}');
      } else if (path.endsWith('/redirect')) {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader,
            'http://192.168.10.2:${external.port}/external');
      } else if (path.endsWith('/list')) {
        request.response.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        request.response.write('#EXTM3U\n');
      } else {
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes 4-6/7');
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        request.response.add([4, 5, 6]);
      }
      await request.response.close();
    });
    final policy = MobileLanHttp(
      network: (_) async => network,
      // Fake the physical private interface only; HTTP runs over actual
      // independent sockets with production redirect and range switches.
      newUpstream: () => HttpClient()
        ..connectionFactory = ((url, proxy, port) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, url.port)),
    );
    final api = JellyfinApi(client: policy);
    final reader = HttpClient();
    try {
      final base = Uri.parse('http://192.168.10.2:${server.port}/jf');
      await expectLater(policy.get(base), throwsA(isA<http.ClientException>()));
      await policy.authorize(base);
      api.setServer(base.toString());
      await api.login('viewer', 'example');
      expect(api.token, 'local-only');
      expect(policy.permits(base.replace(port: external.port)), isFalse);
      expect(policy.permits(base.replace(host: '192.168.10.3')), isFalse);
      await expectLater(policy.get(base.replace(port: external.port)),
          throwsA(isA<http.ClientException>()));
      await expectLater(policy.get(base.replace(path: '/redirect')),
          throwsA(isA<http.ClientException>()));

      final video = base.replace(path: '/jf/video');
      final relay = policy.relay(video, api.mediaHeaders, image: false);
      expect(relay.host, '127.0.0.1');
      expect(relay.toString(), isNot(contains('local-only')));
      final get = await reader.getUrl(relay);
      get.headers.set(HttpHeaders.rangeHeader, 'bytes=4-6');
      get.headers
          .set(HttpHeaders.authorizationHeader, 'untrusted-loopback-value');
      final response = await get.close();
      expect(response.statusCode, 206);
      expect(response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 4-6/7');
      expect(await response.expand((x) => x).toList(), [4, 5, 6]);
      expect(received.last.$2, contains('local-only'));
      expect(received.last.$2, isNot(contains('untrusted-loopback-value')));
      expect(received.last.$3, 'bytes=4-6');

      for (final path in ['/redirect', '/list']) {
        final link = policy.relay(base.replace(path: path), api.mediaHeaders,
            image: false);
        final result = await (await reader.getUrl(link)).close();
        expect(result.statusCode, path == '/redirect' ? 502 : 415);
        await result.drain<void>();
      }
      expect(externalHits, 0);
      expect(
          () => policy.relay(
              base.replace(path: '/movie.m3u8'), api.mediaHeaders,
              image: false),
          throwsA(isA<JellyfinApiException>()));

      final oldCount = received.length;
      network = 'wifi-2';
      await expectLater(policy.get(base), throwsA(isA<http.ClientException>()));
      expect(received.length, oldCount);
      expect(policy.permits(video), isFalse);
      expect(() => policy.relay(video, api.mediaHeaders, image: false),
          throwsA(isA<JellyfinApiException>()));
    } finally {
      api.dispose();
      reader.close(force: true);
      await server.close(force: true);
      await external.close(force: true);
    }
  });
}

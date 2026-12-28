import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_cinema_mobile/mobile_lan_http.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('relay evicts the least recently used ticket when full', () async {
    final transport = MobileLanHttp(secure: MockClient((_) async {
      return http.Response('video', HttpStatus.ok);
    }));
    addTearDown(transport.close);

    Future<Uri> issue(int id) async => (await transport.relayHttpsVideo(
          Uri.https('jellyfin.test', '/Videos/$id/stream'),
          const {},
        )).url;

    final active = await issue(0);
    final reissued = await issue(1);
    final idle = await issue(2);
    for (var i = 3; i < 12000; i++) {
      await issue(i);
    }
    expect((await http.get(active)).statusCode, HttpStatus.ok);
    expect(await issue(1), reissued);
    final invalid = idle.replace(path: '${idle.path}.ts');
    expect((await http.get(invalid)).statusCode, HttpStatus.notFound);

    await issue(12000);
    expect((await http.get(idle)).statusCode, HttpStatus.notFound);
    expect((await http.get(active)).statusCode, HttpStatus.ok);
    expect((await http.get(reissued)).statusCode, HttpStatus.ok);
    expect(await issue(2), isNot(idle));
  });

  test('HTTPS playback diagnostic relay preserves byte ranges and body', () async {
    final origin = Uri.parse('https://jellyfin.test/Videos/id/stream');
    final transport = MobileLanHttp(secure: MockClient((request) async {
      expect(request.url, origin);
      expect(request.headers['range'], 'bytes=4-6');
      expect(request.headers['accept-encoding'], 'identity');
      expect(request.headers['authorization'], 'test-origin');
      return http.Response.bytes([4, 5, 6], 206, headers: {
        'content-type': 'video/mp4',
        'content-range': 'bytes 4-6/7',
        'accept-ranges': 'bytes',
      });
    }));
    addTearDown(transport.close);
    final trace = MobileLanReadTrace();
    final source = await transport.relayHttpsVideo(
        origin, const {'authorization': 'test-origin'}, trace: trace);
    expect(source.url.host, '127.0.0.1');
    expect(source.headers, isEmpty);
    final response = await http.get(source.url, headers: {'Range': 'bytes=4-6'});
    expect(response.statusCode, 206);
    expect(response.headers['content-range'], 'bytes 4-6/7');
    expect(response.bodyBytes, [4, 5, 6]);
    expect(trace.bytes, 3);
  });

  test('LAN playback works with an absent optional Lua downloader option', () async {
    final options = {
      'options/access-references': 'yes',
      'options/autoload-files': 'yes',
    };
    final writes = <String>[];
    Future<String> read(String key) async => options[key] ?? '';
    Future<void> write(String key, String value) async {
      writes.add(key);
      options[key] = value;
    }
    await protectLanMpvOptions(read: read, write: write);
    expect(writes, isNot(contains('options/ytdl')));
    expect(options['options/access-references'], 'no');
    expect(options['options/autoload-files'], 'no');
    options['options/ytdl'] = 'yes';
    await protectLanMpvOptions(read: read, write: write);
    expect(options['options/ytdl'], 'no');
    await expectLater(
        protectLanMpvOptions(read: (_) async => '', write: (_, __) async {}),
        throwsA(isA<JellyfinApiException>()));
  });

  test('LAN HTTP requires consent for an IPv4 or hostname', () {
    for (final host in [
      '10.0.0.8',
      '172.16.0.1',
      '172.31.0.5',
      '192.168.3.8',
      'jellyfin.home.arpa',
      'media.local'
    ]) {
      final url = 'http://$host:8096/jellyfin';
      expect(() => mobileServer(url), throwsFormatException);
      expect(mobileServer(url, allowLanHttp: true).host, host);
    }
    for (final invalid in [
      'http://localhost',
      'http://0x7f000001',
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

  for (final local in [false, true]) {
    test('video 302 from ${local ? 'trusted HTTP' : 'HTTPS'} excludes the Jellyfin token', () async {
      const signed = 'https://cdn.test/media.mkv?ticket=a%2Fb%2Bc&z=one&z=two';
      final originHits = <(String?, String?)>[];
      final cdnHits = <(String, String?, String?)>[];
      final localServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => localServer.close(force: true));
      localServer.listen((request) async {
        originHits.add((request.headers.value('authorization'),
            request.headers.value('range')));
        request.response.statusCode = 302;
        request.response.headers.set('location', signed);
        await request.response.close();
      });
      final base = local
          ? Uri.parse('http://10.0.0.111:${localServer.port}/jellyfin')
          : Uri.parse('https://jellyfin.test/jellyfin');
      final policy = MobileLanHttp(
        secure: MockClient((request) async {
          expect(request.followRedirects, isFalse);
          if (request.url.host == base.host) {
            originHits.add((request.headers['authorization'],
                request.headers['range']));
            return http.Response('', 302, headers: {'location': signed});
          }
          cdnHits.add((request.url.toString(), request.headers['authorization'],
              request.headers['range']));
          expect(request.headers['cookie'], isNull);
          final range = request.headers['range'];
          if (range != 'bytes=4-6') {
            final contentRange = switch (range) {
              'bytes=7-' || 'bytes=8-' => 'bytes */7',
              'bytes=9-' => 'bytes 0-6/7',
              _ => null,
            };
            return http.Response(
              'Range error',
              HttpStatus.requestedRangeNotSatisfiable,
              headers: {
                if (contentRange != null) 'content-range': contentRange,
              },
            );
          }
          return http.Response.bytes([4, 5, 6], 206, headers: {
            'content-type': 'video/x-matroska',
            'content-range': 'bytes 4-6/7',
            'accept-ranges': 'bytes',
          });
        }),
        network: (_) async =>
            const MobileLanNetwork('test-wifi', '11.0.0.1', '10.0.0.111'),
        newUpstream: () => HttpClient()
          ..connectionFactory = ((url, proxy, port) =>
              Socket.startConnect(InternetAddress.loopbackIPv4, url.port)),
      );
      final api = JellyfinApi(client: policy)
        ..restoreSession(serverUrl: base.toString(), savedToken: 'only-origin',
            savedUserId: 'test', savedUsername: 'test');
      mobileLanSessions[api] = policy;
      final reader = http.Client();
      try {
        if (local) await policy.authorize(base);
        final media = await MobileLanMedia.resolveVideo(api,
            base.replace(path: '/jellyfin/Videos/id/stream.mkv'),
            relayHttpsOriginal: !local);
        if (!local) {
          expect(media.url.toString(), signed);
          expect(media.headers, isEmpty);
          expect(media.relay, isFalse);
          expect(originHits, hasLength(1));
          expect(originHits.single.$1, contains('only-origin'));
          expect(originHits.single.$2, 'bytes=0-0');
          expect(cdnHits, isEmpty);
          return;
        }
        expect(media.url.host, '127.0.0.1');
        expect(media.headers, isEmpty);
        final reply = await reader.get(media.url, headers: {'Range': 'bytes=4-6'});
        expect(reply.statusCode, 206);
        expect(reply.headers['content-range'], 'bytes 4-6/7');
        expect(reply.bodyBytes, [4, 5, 6]);
        expect(originHits, hasLength(1));
        expect(originHits.single.$1, contains('only-origin'));
        expect(originHits.single.$2, 'bytes=4-6');
        expect(cdnHits, [(signed, null, 'bytes=4-6')]);
        for (final (range, contentRange) in [
          ('bytes=7-', 'bytes */7'),
          ('bytes=8-', 'bytes */7'),
          ('bytes=9-', null),
          ('bytes=10-', null),
        ]) {
          final response = await reader.get(media.url, headers: {'Range': range});
          expect(response.statusCode, HttpStatus.requestedRangeNotSatisfiable);
          expect(response.headers['content-range'], contentRange);
          expect(response.bodyBytes, isEmpty);
          expect(originHits.last.$2, range);
          expect(cdnHits.last, (signed, null, range));
        }
      } finally {
        reader.close();
        api.dispose();
      }
    });
  }

  test('non-redirect HTTPS playback stays on the native origin path', () async {
    final source = Uri.parse('https://jellyfin.test/jf/Videos/id/stream.mkv');
    final policy = MobileLanHttp(secure: MockClient((request) async {
      expect(request.url, source);
      expect(request.headers['range'], 'bytes=0-0');
      return http.Response.bytes([0], 206);
    }));
    final api = JellyfinApi(client: policy)
      ..restoreSession(serverUrl: 'https://jellyfin.test/jf',
          savedToken: 'origin-token', savedUserId: 'test', savedUsername: 'test');
    addTearDown(api.dispose);
    mobileLanSessions[api] = policy;

    final result = await MobileLanMedia.resolveVideo(api, source);
    expect(result.url, source);
    expect(result.headers['Authorization'], contains('origin-token'));
    expect(result.relay, isFalse);
  });

  test('same-origin HTTPS redirect retains authorization without a relay', () async {
    final start = Uri.parse('https://jellyfin.test/jf/Videos/id/stream');
    final target = start.resolve('final.mkv');
    final policy = MobileLanHttp(secure: MockClient((request) async {
      expect(request.headers['authorization'], contains('origin-token'));
      if (request.url == start) {
        return http.Response('', 302, headers: {'location': 'final.mkv'});
      }
      expect(request.url, target);
      return http.Response.bytes([0], 206);
    }));
    final api = JellyfinApi(client: policy)
      ..restoreSession(serverUrl: 'https://jellyfin.test/jf',
          savedToken: 'origin-token', savedUserId: 'test', savedUsername: 'test');
    addTearDown(api.dispose);
    mobileLanSessions[api] = policy;
    final media = await MobileLanMedia.resolveVideo(api, start);
    expect(media.url, target);
    expect(media.headers['Authorization'], contains('origin-token'));
    expect(media.relay, isFalse);
  });

  test('real HTTP login and relay range stay on the one approved origin',
      () async {
    final external = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <(String, String?, String?)>[];
    var externalHits = 0;
    MobileLanNetwork? network = const MobileLanNetwork(
        'boot:1:wifi-1', '192.168.10.70', '192.168.10.2');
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
        if (request.headers.value(HttpHeaders.acceptEncodingHeader) != 'identity') {
          request.response.headers.contentType = ContentType.json;
          request.response.add([0x80, 0x81]);
          await request.response.close();
          return;
        }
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
        final type = switch (path) {
          '/jf/video.mxf' => 'application/mxf',
          '/jf/video.rm' => 'application/vnd.rn-realmedia',
          '/jf/audio' => 'application/x-audio-container',
          _ => 'video/mp4',
        };
        request.response.headers.set(HttpHeaders.contentTypeHeader, type);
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
      final trace = MobileLanReadTrace();
      final relay = policy.relay(video, api.mediaHeaders, image: false, trace: trace);
      final other = MobileLanReadTrace();
      expect(policy.relay(video, api.mediaHeaders, image: false, trace: other),
          isNot(relay));
      expect(trace.requests, 0);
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
      expect(trace.requests, 1);
      expect(trace.upstreamStatus, 206);
      expect(trace.relayStatus, 206);
      expect(trace.bytes, 3);
      expect(other.requests, 0);
      expect(received.last.$2, contains('local-only'));
      expect(received.last.$2, isNot(contains('untrusted-loopback-value')));
      expect(received.last.$3, 'bytes=4-6');

      for (final (path, contentType) in [
        ('/jf/video.mxf', 'application/mxf'),
        ('/jf/video.rm', 'application/vnd.rn-realmedia'),
        ('/jf/audio', 'application/x-audio-container'),
      ]) {
        final link = policy.relay(base.replace(path: path), api.mediaHeaders,
            image: false);
        final request = await reader.getUrl(link);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=4-6');
        final result = await request.close();
        expect(result.statusCode, HttpStatus.partialContent);
        expect(result.headers.value(HttpHeaders.contentTypeHeader), contentType);
        expect(result.headers.value(HttpHeaders.contentRangeHeader),
            'bytes 4-6/7');
        expect(await result.expand((chunk) => chunk).toList(), [4, 5, 6]);
        expect(received.last.$3, 'bytes=4-6');
      }
      final image = policy.relay(video, api.mediaHeaders, image: true);
      final wrongImageType = await (await reader.getUrl(image)).close();
      expect(wrongImageType.statusCode, HttpStatus.unsupportedMediaType);
      await wrongImageType.drain<void>();

      for (final path in ['/redirect', '/list']) {
        final link = policy.relay(base.replace(path: path), api.mediaHeaders,
            image: false);
        final result = await (await reader.getUrl(link)).close();
        expect(result.statusCode, path == '/redirect' ? 502 : 415);
        await result.drain<void>();
      }
      expect(externalHits, 0);
      final oldCount = received.length;
      network = null;
      await expectLater(policy.get(base), throwsA(isA<http.ClientException>()));
      expect(received.length, oldCount);
      network = const MobileLanNetwork(
          'boot:1:wifi-1', '192.168.10.88', '192.168.10.2');
      final recovered = await (await reader.getUrl(relay)).close();
      expect(recovered.statusCode, 206);
      await recovered.drain<void>();

      network = const MobileLanNetwork(
          'boot:1:wifi-2', '192.168.10.88', '192.168.10.2');
      final countBeforeSwitch = received.length;
      await expectLater(
          policy.get(base), throwsA(isA<MobileLanReconfirmationRequired>()));
      expect(received.length, countBeforeSwitch);
      await policy.reconfirm();
      expect(api.token, 'local-only');
      expect(
          await policy.get(video).then((response) => response.statusCode), 206);
    } finally {
      api.dispose();
      reader.close(force: true);
      await server.close(force: true);
      await external.close(force: true);
    }
  });
  test('restore only authorizes the recorded network and the pinned DNS peer',
      () async {
    var network = const MobileLanNetwork(
        'boot:1:handle-3', '192.168.1.40', '192.168.1.9');
    final policy = MobileLanHttp(network: (_) async => network);
    addTearDown(policy.close);
    final server = Uri.parse('http://media.local:8096/jf');
    const saved = MobileLanGrant('boot:1:handle-3', '192.168.1.9');
    await policy.authorize(server, remembered: saved);
    network = const MobileLanNetwork(
        'boot:2:handle-3', '192.168.1.40', '192.168.1.9');
    await expectLater(policy.authorize(server, remembered: saved),
        throwsA(isA<MobileLanReconfirmationRequired>()));
    network = const MobileLanNetwork(
        'boot:1:handle-3', '192.168.1.40', '192.168.1.11');
    await expectLater(policy.authorize(server, remembered: saved),
        throwsA(isA<MobileLanReconfirmationRequired>()));
    network = const MobileLanNetwork(
        'boot:1:handle-3', '192.168.1.40', '203.0.113.1');
    await expectLater(
        policy.authorize(server), throwsA(isA<MobileLanUnavailable>()));
  });

  test(
      'HLS relays master, media lists and segments without exposing upstream addresses',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final hits = <String>[];
    server.listen((request) async {
      final path = request.uri.path;
      hits.add(path);
      expect(request.headers.value(HttpHeaders.authorizationHeader),
          'fixed-session');
      switch (path) {
        case '/jf/Videos/a/master.m3u8':
          request.response.headers.contentType = ContentType('text', 'html');
          request.response.write(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=400\nmain.m3u8?api_key=never-export\n');
        case '/jf/Videos/a/main.m3u8':
          request.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          request.response.write(
              '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:3,\npart.ts?api_key=never-export\n#EXT-X-ENDLIST\n');
        case '/jf/Videos/a/malicious.m3u8':
          request.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          request.response
              .write('#EXTM3U\n#EXTINF:3,\nhttp://unsafe.local/private.ts\n');
        case '/jf/Videos/a/bad-key.m3u8':
          request.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          request.response.write(
              '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="my-key"\n#EXTINF:3,\npart.ts\n');
        case '/jf/Videos/a/subvert.m3u8':
          request.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          request.response.write('#EXTM3U\n#EXTINF:3,\n/other-app/file.ts\n');
        case '/jf/Videos/a/login.m3u8':
          request.response.headers.contentType = ContentType('text', 'html');
          request.response.write('<html>Sign in</html>');
        case '/jf/Videos/a/init.mp4':
          request.response.headers.contentType = ContentType('video', 'mp4');
          request.response.add([0, 0, 0, 8, 102, 116, 121, 112]);
        case '/jf/Videos/a/part.ts':
          request.response.headers.contentType =
              ContentType('application', 'x-custom-segment');
          request.response.add([0x47, 0, 0, 0, 0, 0, 0, 0]);
        default:
          request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    final policy = MobileLanHttp(
      network: (_) async =>
          const MobileLanNetwork('wifi', '192.168.1.40', '192.168.1.9'),
      newUpstream: () => HttpClient()
        ..connectionFactory = ((url, proxy, port) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, url.port)),
    );
    final client = http.Client();
    addTearDown(client.close);
    addTearDown(policy.close);
    final base = Uri.parse('http://media.local:${server.port}/jf');
    await policy.authorize(base);
    Uri ticket(String playlist) => policy.relay(
        base.replace(path: '/jf/Videos/a/$playlist'),
        {'Authorization': 'fixed-session'},
        image: false);
    final manifest =
        await client.get(ticket('master.m3u8'), headers: {'Range': 'bytes=0-'});
    expect(manifest.statusCode, 200);
    expect(manifest.body, isNot(contains('never-export')));
    final variant = Uri.parse(manifest.body.trim().split('\n').last);
    expect(variant.host, '127.0.0.1');
    final media = await client.get(variant);
    expect(media.statusCode, 200);
    expect(media.body, isNot(contains('never-export')));
    final init =
        Uri.parse(RegExp(r'URI="([^"]+)"').firstMatch(media.body)!.group(1)!);
    final segment = Uri.parse(
        media.body.split('\n').firstWhere((line) => line.startsWith('http:')));
    expect(init.host, '127.0.0.1');
    expect(segment.host, '127.0.0.1');
    expect(
        (await client.get(init)).bodyBytes, [0, 0, 0, 8, 102, 116, 121, 112]);
    expect((await client.get(segment)).bodyBytes, [0x47, 0, 0, 0, 0, 0, 0, 0]);
    for (final name in [
      'malicious.m3u8', 'bad-key.m3u8', 'subvert.m3u8', 'login.m3u8',
    ]) {
      expect((await client.get(ticket(name))).statusCode, 502);
    }
    expect(hits, hasLength(8));
  });
}

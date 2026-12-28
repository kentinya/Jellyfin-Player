import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_lan_hls.dart';

final mobileLanSessions = Expando<MobileLanHttp>('mobile LAN transport');
final _lanName = RegExp(
    r'^(?=.{1,253}$)(?=.*[a-z])(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$');
final _httpAuthority = RegExp(
    r'^http://([a-zA-Z0-9.-]+)(?::[0-9]{1,5})?(?:/|$)',
    caseSensitive: false);

Uri mobileServer(String input, {bool allowLanHttp = false}) {
  final raw = input.trim();
  final uri = Uri.tryParse(raw);
  if (uri != null &&
      uri.host.isNotEmpty &&
      !uri.authority.contains('@') &&
      !raw.contains(r'\') &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.port > 0 &&
      uri.port <= 65535) {
    if (uri.scheme == 'https') return uri;
    final host = _httpAuthority.firstMatch(raw)?.group(1)?.toLowerCase();
    if (allowLanHttp &&
        host != null &&
        host == uri.host &&
        (isPrivateLanHost(host) ||
            (_lanName.hasMatch(host) &&
                host != 'localhost' &&
                !host.endsWith('.localhost') &&
                !RegExp(r'^0x[0-9a-f.]+$').hasMatch(host)))) {
      return uri;
    }
  }
  throw const FormatException('请输入 HTTPS 服务器地址，或明确允许局域网 HTTP（私有 IPv4 或局域网域名）。');
}

bool isPrivateLanHost(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final nums = parts.map(int.tryParse).toList();
  for (var i = 0; i < nums.length; i++) {
    final n = nums[i];
    if (n == null || n < 0 || n > 255 || n.toString() != parts[i]) return false;
  }
  return nums[0] == 10 ||
      (nums[0] == 172 && nums[1]! >= 16 && nums[1]! <= 31) ||
      (nums[0] == 192 && nums[1] == 168);
}

/// Per-attempt counters only. No addresses, headers, or media data are retained.
class MobileLanReadTrace {
  int requests = 0;
  int bytes = 0;
  int? upstreamStatus;
  int? relayStatus;

  int? get activeReadBytes => requests > 0 ? bytes : null;

  bool get upstreamReadFailed {
    final status = upstreamStatus;
    return status != null &&
        status >= HttpStatus.badRequest &&
        status != HttpStatus.requestedRangeNotSatisfiable;
  }

  String get summary {
    if (requests == 0) return '原片中转：未收到内核读取请求';
    final upstream = upstreamStatus?.toString() ?? '未收到响应';
    final relay = relayStatus?.toString() ?? '处理中';
    return '原片中转：上游 $upstream · 手机中转 $relay · 中转读取 $bytes 字节';
  }

  Stream<List<int>> count(Stream<List<int>> input) => input.map((chunk) {
    bytes += chunk.length;
    return chunk;
  });
}

class MobileLanMedia {
  const MobileLanMedia(this.url, this.headers,
      {this.relay = false, this.hls = false});
  final Uri url;
  final Map<String, String> headers;
  final bool relay, hls;

  /// A direct, same-origin HTTPS original can use the phone's range relay.
  /// Redirect targets keep their own direct connection and header policy.
  static Future<MobileLanMedia> resolveVideo(JellyfinApi api, Uri uri,
      {MobileLanReadTrace? trace, bool relayHttpsOriginal = false}) async {
    if (uri.scheme != 'https') return resolve(api, uri, image: false, trace: trace);
    final base = Uri.parse(api.baseUrl);
    if (!_sameMediaOrigin(base, uri)) return MobileLanMedia(uri, const {});
    final transport = mobileLanSessions[api];
    if (transport != null && !isLanManifest(uri)) {
      final redirected = await transport.httpsVideoRedirect(uri, api.mediaHeaders);
      if (redirected != null) {
        return MobileLanMedia(redirected,
            _sameMediaOrigin(base, redirected) ? api.mediaHeaders : const {});
      }
      if (relayHttpsOriginal) {
        return transport.relayHttpsVideo(uri, api.mediaHeaders, trace: trace);
      }
    }
    return resolve(api, uri, image: false);
  }

  static MobileLanMedia resolve(JellyfinApi api, Uri uri,
      {required bool image, MobileLanReadTrace? trace}) {
    if (uri.scheme == 'https') return MobileLanMedia(uri, api.mediaHeaders);
    final lan = mobileLanSessions[api];
    if (lan == null) throw StateError('局域网 HTTP 未获授权');
    return MobileLanMedia(
        lan.relay(uri, api.mediaHeaders, image: image, trace: trace), const {},
        relay: true, hls: !image && _isHls(uri));
  }
}

bool _sameMediaOrigin(Uri a, Uri b) =>
    a.scheme == b.scheme && a.host == b.host && a.port == b.port;

class MobileLanNetwork {
  const MobileLanNetwork(this.identity, this.localIp, this.peerIp);
  final String identity, localIp, peerIp;
}

class MobileLanGrant {
  const MobileLanGrant(this.networkId, this.peerIp);
  final String networkId, peerIp;
}

class MobileLanReconfirmationRequired implements Exception {
  const MobileLanReconfirmationRequired();
  @override
  String toString() => '当前网络或服务器 IP 已变更。请确认局域网后重试，不必重输密码。';
}

class MobileLanUnavailable implements Exception {
  const MobileLanUnavailable();
  @override
  String toString() => '当前 Wi-Fi / 网线未找到可直达的私有 IPv4 服务器。';
}

/// One approved HTTP origin and resolved private peer. Transport may be
/// rebuilt after a local DHCP change without deleting tokens or relay tickets.
class MobileLanHttp extends http.BaseClient {
  MobileLanHttp({
    http.Client? secure,
    HttpClient Function()? newUpstream,
    Future<MobileLanNetwork?> Function(String)? network,
  })  : _secure = secure ?? http.Client(),
        _newUpstream = newUpstream ?? HttpClient.new,
        _bindSocket = newUpstream == null,
        _network = network ?? _androidNetwork;

  static const _channel = MethodChannel('app.jellyfincinema/lan_http');
  static Future<MobileLanNetwork?> _androidNetwork(String host) async {
    final data = await _channel
        .invokeMapMethod<String, String>('network', {'host': host});
    final id = data?['id'], local = data?['local'], peer = data?['peer'];
    return id == null || local == null || peer == null
        ? null
        : MobileLanNetwork(id, local, peer);
  }

  final http.Client _secure;
  final HttpClient Function() _newUpstream;
  final bool _bindSocket;
  Timer? _guard;
  Future<MobileLanNetwork?>? _lookupInFlight;
  final Future<MobileLanNetwork?> Function(String) _network;
  final _random = Random.secure();
  Uri? _origin;
  MobileLanGrant? _grant;
  String? _sourceIp;
  bool _notified = false;
  void Function()? onTrustRequired;
  void Function()? onTrustRestored;
  HttpClient? _upstream;
  IOClient? _client;
  HttpServer? _bridge;
  final _tickets = <String, (Uri, Map<String, String>, bool, String, MobileLanReadTrace?)>{};
  final _paths = <(Uri, bool, String), String>{};
  int _revision = 0;
  bool _closed = false;
  MobileLanGrant? get grant => _grant;
  bool get requiresConfirmation => _notified;
  static const _singleRange = r'^bytes=(?:[0-9]+-[0-9]*|-[0-9]+)$';

  Future<MobileLanNetwork?> _lookup(String host) async {
    final current = _lookupInFlight;
    if (current != null) return current;
    final pending = Future<MobileLanNetwork?>.sync(() => _network(host))
        .timeout(const Duration(seconds: 5))
        .then((result) {
      if (result == null ||
          result.identity.isEmpty ||
          !isPrivateLanHost(result.peerIp) ||
          InternetAddress.tryParse(result.localIp)?.type !=
              InternetAddressType.IPv4 ||
          (isPrivateLanHost(host) && result.peerIp != host)) {
        return null;
      }
      return result;
    }).catchError((Object _) => null);
    _lookupInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_lookupInFlight, pending)) _lookupInFlight = null;
    }
  }

  Future<void> authorize(Uri uri, {MobileLanGrant? remembered}) async {
    revoke();
    if (_closed) throw StateError('此连接已关闭');
    final revision = _revision;
    final target = mobileServer(uri.toString(), allowLanHttp: true);
    if (target.scheme != 'http') return;
    final network = await _lookup(target.host);
    if (network == null || revision != _revision || _closed) {
      throw const MobileLanUnavailable();
    }
    if (remembered != null && !_matches(remembered, network)) {
      throw const MobileLanReconfirmationRequired();
    }
    final bridge = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (revision != _revision || _closed) {
      await bridge.close(force: true);
      throw StateError('此连接已关闭');
    }
    _bridge = bridge;
    _origin = target;
    _grant = MobileLanGrant(network.identity, network.peerIp);
    _openUpstream(network);
    _guard = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!permits(target)) return;
      try {
        await _ensureNetwork(target);
      } catch (_) {
        // Close only sockets until the approved network returns. Preserve
        // the grant, token and opaque relay URLs.
      }
    });
    bridge.listen((request) => unawaited(_serve(request)));
  }

  static bool _matches(MobileLanGrant grant, MobileLanNetwork network) =>
      grant.networkId == network.identity && grant.peerIp == network.peerIp;

  Future<void> reconfirm() async {
    final target = _origin;
    if (target == null || _closed) throw StateError('局域网会话已结束');
    final revision = _revision;
    final network = await _lookup(target.host);
    if (network == null || revision != _revision) {
      throw const FormatException('当前网络还未连接到此服务器。');
    }
    _grant = MobileLanGrant(network.identity, network.peerIp);
    if (_notified) onTrustRestored?.call();
    _notified = false;
    _openUpstream(network);
  }

  void _closeUpstream() {
    final client = _client;
    _client = null;
    final upstream = _upstream;
    _upstream = null;
    _sourceIp = null;
    client?.close();
    upstream?.close(force: true);
  }

  void _openUpstream(MobileLanNetwork network) {
    _closeUpstream();
    _sourceIp = network.localIp;
    final upstream = _upstream = _newUpstream()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 12);
    upstream.findProxy = (_) => 'DIRECT';
    if (_bindSocket) {
      upstream.connectionFactory = (url, proxyHost, proxyPort) async {
        if (proxyHost != null || proxyPort != null) {
          throw http.ClientException('局域网连接不使用代理');
        }
        final revision = _revision;
        bool current(MobileLanNetwork? check) =>
            permits(url) &&
            check != null &&
            _matches(_grant!, check) &&
            check.localIp == network.localIp &&
            identical(_upstream, upstream) &&
            revision == _revision;
        if (!current(await _lookup(url.host))) {
          throw http.ClientException('局域网连接已变更');
        }
        final task = await Socket.startConnect(
            InternetAddress(network.peerIp), url.port,
            sourceAddress: InternetAddress(network.localIp));
        // Recheck after TCP connects and before the HTTP client can write headers.
        return ConnectionTask.fromSocket(task.socket.then((socket) async {
          if (!current(await _lookup(url.host))) {
            socket.destroy();
            throw http.ClientException('局域网连接已变更');
          }
          return socket;
        }), task.cancel);
      };
    }
    _client = IOClient(upstream);
  }

  bool permits(Uri uri) {
    final origin = _origin;
    return !_closed &&
        origin != null &&
        uri.scheme == 'http' &&
        uri.host == origin.host &&
        uri.port == origin.port &&
        !uri.authority.contains('@') &&
        !uri.hasFragment;
  }

  Future<void> _ensureNetwork(Uri uri) async {
    if (!permits(uri)) throw http.ClientException('该地址未获局域网 HTTP 授权');
    final revision = _revision;
    final network = await _lookup(uri.host);
    if (revision != _revision || !permits(uri)) {
      throw http.ClientException('局域网会话已结束');
    }
    if (network == null) {
      _closeUpstream();
      throw http.ClientException('局域网暂时不可用，可在连接恢复后重试');
    }
    if (!_matches(_grant!, network)) {
      _closeUpstream();
      if (!_notified) {
        _notified = true;
        onTrustRequired?.call();
      }
      throw const MobileLanReconfirmationRequired();
    }
    if (_notified) onTrustRestored?.call();
    _notified = false;
    if (_client == null || _sourceIp != network.localIp) _openUpstream(network);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.scheme == 'https') {
      request.followRedirects = false;
      return _secure.send(request);
    }
    await _ensureNetwork(request.url);
    request.followRedirects = false;
    // Only the small LAN API responses: avoid proxy compression/charset
    // mismatches without retrying login or changing media streaming.
    if (request.headers[HttpHeaders.acceptHeader] == 'application/json') {
      request.headers[HttpHeaders.acceptEncodingHeader] = 'identity';
    }
    final response = await _client!.send(request);
    if (response.statusCode >= 300 &&
        response.statusCode < 400 &&
        response.statusCode != 304) {
      await response.stream.listen((_) {}).cancel();
      throw http.ClientException('局域网 HTTP 不跟随跳转，请使用最终服务器地址');
    }
    return response;
  }

  Uri relay(Uri uri, Map<String, String> headers, {required bool image, MobileLanReadTrace? trace}) {
    final bridge = _bridge;
    if (bridge == null || !permits(uri)) {
      throw const JellyfinApiException('局域网 HTTP 未获授权或网络已变更，请重新连接。');
    }
    final hls = !image && _isHls(uri);
    if (!image && !hls && isLanManifest(uri)) {
      throw const JellyfinApiException('局域网 HTTP 不支持 DASH 或文件引用列表。');
    }
    return _ticket(uri, headers, image: image, suffix: hls ? '.m3u8' : '', trace: hls || image ? null : trace);
  }

  Future<MobileLanMedia> relayHttpsVideo(Uri uri, Map<String, String> headers,
      {MobileLanReadTrace? trace}) async {
    if (_closed ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasFragment ||
        isLanManifest(uri)) {
      throw const FormatException('无效的 HTTPS 原片中转地址');
    }
    if (_bridge == null) {
      final revision = _revision;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_closed || revision != _revision) {
        await server.close(force: true);
        throw StateError('此连接已关闭');
      }
      if (_bridge == null) {
        _bridge = server;
        server.listen((request) => unawaited(_serve(request)));
      } else {
        await server.close(force: true);
      }
    }
    return MobileLanMedia(
        _ticket(uri, headers, image: false, suffix: '', trace: trace),
        const {},
        relay: true);
  }

  Future<Uri?> httpsVideoRedirect(Uri origin, Map<String, String> headers) async {
    final revision = _revision;
    var uri = origin;
    final visited = <Uri>{};
    final duration = Stopwatch()..start();
    const budget = Duration(seconds: 2);
    try {
      while (visited.length < 5 && visited.add(uri) &&
          revision == _revision && !_closed && duration.elapsed < budget) {
        final request = http.Request('GET', uri)
          ..followRedirects = false
          ..headers.addAll(headers)
          ..headers[HttpHeaders.rangeHeader] = 'bytes=0-0'
          ..headers[HttpHeaders.acceptEncodingHeader] = 'identity';
        final pending = _secure.send(request).then((response) {
          unawaited(response.stream.listen((_) {}).cancel());
          return response;
        });
        final response = await pending.timeout(budget - duration.elapsed);
        if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          // A direct HTTPS source continues to use the original player path.
          return uri == origin ? null : uri;
        }
        final location = response.headers[HttpHeaders.locationHeader];
        if (location == null || location.isEmpty ||
            location.contains(RegExp(r'[\x00-\x20\x7f\\]'))) {
          throw const FormatException('服务器的视频跳转地址无效。');
        }
        final next = uri.resolve(location);
        if (next.scheme != 'https' || next.host.isEmpty ||
            next.authority.contains('@') || next.hasFragment) {
          throw const FormatException('HTTPS 视频不能跳转到不安全的地址。');
        }
        if (!_sameMediaOrigin(origin, next)) {
          // The player contacts the CDN directly; no Jellyfin headers cross.
          return next;
        }
        uri = next;
      }
      if (visited.length > 1) {
        throw const FormatException('服务器的视频跳转过多。');
      }
    } on TimeoutException {
      // A slow probe must not prevent previously playable direct HTTPS media.
    } on http.ClientException {
      // Let the existing engine handle native transport errors as before.
    } on IOException {
      // Platform TLS/network problems are reported by the existing path.
    }
    return null;
  }

  Future<http.StreamedResponse> _readMedia(
    Uri origin,
    String method,
    Map<String, String> headers, {
    required bool redirects,
    String? range,
  }) async {
    final revision = _revision;
    var target = origin;
    var forwardCredentials = true;
    final visited = <Uri>{};
    for (var hop = 0; hop <= 5; hop++) {
      if (_closed || _revision != revision || !visited.add(target)) break;
      final request = http.Request(method, target)..followRedirects = false;
      if (forwardCredentials) request.headers.addAll(headers);
      if (range != null) request.headers[HttpHeaders.rangeHeader] = range;
      request.headers[HttpHeaders.acceptEncodingHeader] = 'identity';
      final http.Client client;
      if (target.scheme == 'http') {
        await _ensureNetwork(target);
        client = _client!;
      } else {
        client = _secure;
      }
      final response = await client.send(request)
          .timeout(const Duration(seconds: 20));
      if (!redirects || !const {301, 302, 303, 307, 308}
          .contains(response.statusCode)) {
        return response;
      }
      final location = response.headers[HttpHeaders.locationHeader];
      await response.stream.listen((_) {}).cancel();
      if (location == null || location.isEmpty ||
          location.contains(RegExp(r'[\x00-\x20\x7f\\]'))) {
        break;
      }
      final next = target.resolve(location);
      if (next.host.isEmpty || next.authority.contains('@') || next.hasFragment ||
          isLanManifest(next) ||
          (next.scheme != 'https' &&
              !(next.scheme == 'http' && _sameMediaOrigin(origin, next) &&
                  _sameMediaOrigin(target, next) && permits(next)))) {
        break;
      }
      // Never copy Jellyfin credentials to another origin, even if the
      // redirect chain eventually returns to the starting host.
      forwardCredentials = forwardCredentials && _sameMediaOrigin(origin, next);
      target = next;
    }
    throw const FormatException('视频跳转地址不受支持或跳转过多。');
  }

  Uri _ticket(Uri uri, Map<String, String> headers,
      {required bool image, required String suffix, MobileLanReadTrace? trace}) {
    final key = (uri, image, suffix);
    final existing = trace == null ? _paths[key] : null;
    final ticket = existing ??
        List.generate(24,
                (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'))
            .join();
    if (trace == null) _paths[key] = ticket;
    // Removing before reinserting moves a reused ticket to the MRU end.
    if (existing != null) _tickets.remove(existing);
    _tickets[ticket] = (uri, Map.unmodifiable(headers), image, suffix, trace);
    if (_tickets.length > 12000) {
      final oldest = _tickets.keys.first;
      final removed = _tickets.remove(oldest)!;
      final oldKey = (removed.$1, removed.$3, removed.$4);
      if (_paths[oldKey] == oldest) _paths.remove(oldKey);
    }
    return Uri.http('127.0.0.1:${_bridge!.port}', '/media/$ticket$suffix');
  }

  Future<void> _serve(HttpRequest request) async {
    final reply = request.response;
    reply.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    MobileLanReadTrace? trace;
    int? httpsRead;
    Stopwatch? elapsed;
    var bytes = 0;
    var lastProgress = 0;
    void logHttpsRead(String message) {
      if (httpsRead != null) {
        debugPrint('CinemaPlayback: https-relay request=$httpsRead '
            'elapsedMs=${elapsed!.elapsedMilliseconds} $message');
      }
    }
    try {
      final match = RegExp(r'^/media/([a-f0-9]{48})(\.[a-z0-9]+)?$')
          .firstMatch(request.uri.path);
      final ticket = match?.group(1);
      final entry = _tickets[ticket];
      if (ticket == null ||
          entry == null ||
          request.uri.hasQuery ||
          request.headers.value(HttpHeaders.hostHeader) !=
              '127.0.0.1:${_bridge?.port}' ||
          request.connectionInfo?.remoteAddress.isLoopback != true ||
          (request.method != 'GET' && request.method != 'HEAD')) {
        reply.statusCode = HttpStatus.notFound;
        return;
      }
      final (uri, headers, image, suffix, candidateTrace) = entry;
      if (request.method == 'GET') {
        trace = candidateTrace;
        if (trace != null) trace.requests++;
      }
      final hls = suffix == '.m3u8';
      if (suffix != (match?.group(2) ?? '')) {
        reply.statusCode = HttpStatus.notFound;
        return;
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null && !RegExp(_singleRange).hasMatch(range)) {
        reply.statusCode = HttpStatus.badRequest;
        return;
      }
      _tickets.remove(ticket);
      _tickets[ticket] = entry;
      if (const bool.fromEnvironment('CINEMA_PLAYBACK_DIAGNOSTICS') &&
          uri.scheme == 'https' && trace != null) {
        httpsRead = trace.requests;
        elapsed = Stopwatch()..start();
        logHttpsRead('start range=${range ?? "none"}');
      }
      final response = await _readMedia(uri, request.method, headers,
          redirects: !image && suffix.isEmpty, range: hls ? null : range);
      if (trace != null) trace.upstreamStatus = response.statusCode;
      if (httpsRead != null) {
        final raw = response.headers[HttpHeaders.contentRangeHeader];
        final contentRange = raw == null
            ? 'none'
            : RegExp(r'^bytes (?:[0-9]+-[0-9]+|\*)/(?:[0-9]+|\*)$')
                    .hasMatch(raw)
                ? raw
                : 'invalid';
        logHttpsRead('headers status=${response.statusCode} '
            'contentRange=$contentRange length=${response.contentLength}');
      }
      if (response.statusCode != 200 && response.statusCode != 206) {
        await response.stream.listen((_) {}).cancel();
        if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
          reply.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          final contentRange =
              response.headers[HttpHeaders.contentRangeHeader]?.trim().toLowerCase();
          final validContentRange = contentRange != null &&
              RegExp(r'^bytes \*/[0-9]+$').hasMatch(contentRange);
          // Media3 uses the resource length to recognize a read at EOF.
          if (validContentRange) {
            reply.headers.set(HttpHeaders.contentRangeHeader, contentRange);
          }
          if (const bool.fromEnvironment('CINEMA_PLAYBACK_DIAGNOSTICS')) {
            final responseRange = validContentRange ? contentRange
                : contentRange == null ? 'missing' : 'invalid';
            debugPrint('CinemaPlayback: relay upstream=416 range=${range ?? "none"} '
                'contentRange=$responseRange forwarded=$validContentRange');
          }
        } else {
          reply.statusCode = HttpStatus.badGateway;
        }
        return;
      }
      if (hls) {
        if (response.statusCode != HttpStatus.ok) {
          await response.stream.listen((_) {}).cancel();
          reply.statusCode = HttpStatus.unsupportedMediaType;
          return;
        }
        reply.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        if (request.method == 'HEAD') return;
        final bytes = <int>[];
        await for (final chunk
            in response.stream.timeout(const Duration(seconds: 10))) {
          if (bytes.length + chunk.length > 2 * 1024 * 1024) {
            throw const FormatException('局域网 HLS 列表过大');
          }
          bytes.addAll(chunk);
        }
        final playlist = rewriteLanHls(utf8.decode(bytes), (raw, manifest) {
          final child = _hlsChild(uri, raw);
          return _ticket(child, headers,
                  image: false,
                  suffix: manifest || _isHls(child)
                      ? '.m3u8'
                      : _segmentSuffix(child))
              .toString();
        });
        reply.write(playlist);
        return;
      }
      final type = response.headers[HttpHeaders.contentTypeHeader]
          ?.split(';').first.trim().toLowerCase() ?? '';
      // Let the playback engine identify media. Playlists must still enter
      // through the HLS path so their child URLs can be validated and rewritten.
      if (image
          ? !type.startsWith('image/') || type == 'image/svg+xml'
          : suffix.isEmpty && const {
              'application/vnd.apple.mpegurl',
              'application/x-mpegurl',
              'audio/mpegurl',
              'audio/x-mpegurl',
              'application/dash+xml',
            }.contains(type)) {
        await response.stream.listen((_) {}).cancel();
        reply.statusCode = HttpStatus.unsupportedMediaType;
        return;
      }
      reply.statusCode = response.statusCode;
      for (final name in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader
      ]) {
        final value = response.headers[name];
        if (value != null) reply.headers.set(name, value);
      }
      if (response.contentLength != null &&
          (suffix.isEmpty || request.method == 'HEAD')) {
        reply.contentLength = response.contentLength!;
      }
      var body = suffix.isEmpty || request.method == 'HEAD'
          ? (trace?.count(response.stream) ?? response.stream)
          : _checkedSegment(response.stream, suffix);
      if (httpsRead != null) {
        body = body.map((chunk) {
          final now = elapsed!.elapsedMilliseconds;
          final first = bytes == 0;
          bytes += chunk.length;
          if (first || now - lastProgress >= 2000) {
            lastProgress = now;
            logHttpsRead('${first ? "first-byte" : "progress"} bytes=$bytes');
          }
          return chunk;
        });
      }
      await reply.addStream(body);
      logHttpsRead('body-done bytes=$bytes');
    } catch (error) {
      logHttpsRead('error type=${error.runtimeType} bytes=$bytes');
      try {
        reply.statusCode = HttpStatus.badGateway;
      } catch (_) {
        // The player may have disconnected after an intentional range seek.
      }
    } finally {
      if (trace != null) trace.relayStatus = reply.statusCode;
      logHttpsRead('end status=${reply.statusCode} bytes=$bytes');
      try {
        await reply.close();
      } catch (_) {}
    }
  }

  static String _segmentSuffix(Uri child) {
    final suffix = RegExp(r'\.(?:ts|m4s|mp4|aac|mp3|ac3|eac3|vtt)$')
        .firstMatch(child.path.toLowerCase())
        ?.group(0);
    if (suffix == null) throw const FormatException('不支持此 HLS 分片类型');
    return suffix;
  }

  /// Do not forward nested manifests disguised as a media segment once mpv
  /// has been granted references to the sanitized, loopback-only playlist.
  Stream<List<int>> _checkedSegment(
      Stream<List<int>> response, String suffix) async* {
    final prefix = <int>[];
    var verified = false;
    await for (final chunk in response) {
      if (verified) {
        yield chunk;
        continue;
      }
      prefix.addAll(chunk);
      if (prefix.length < 8) continue;
      final starts = String.fromCharCodes(prefix.take(6));
      final box = String.fromCharCodes(prefix.sublist(4, 8));
      final synch = prefix[0] == 0xff && (prefix[1] & 0xe0) == 0xe0;
      final permitted = switch (suffix) {
        '.ts' => prefix[0] == 0x47,
        '.mp4' ||
        '.m4s' =>
          const {'ftyp', 'styp', 'sidx', 'moof', 'mdat', 'emsg'}.contains(box),
        '.mp3' || '.aac' => synch || starts.startsWith('ID3'),
        '.ac3' || '.eac3' => prefix[0] == 0x0b && prefix[1] == 0x77,
        '.vtt' => starts == 'WEBVTT',
        _ => false,
      };
      if (!permitted) throw const FormatException('无效的 HLS 分片');
      verified = true;
      yield prefix;
    }
    if (!verified) throw const FormatException('无效的 HLS 分片');
  }

  Uri _hlsChild(Uri parent, String raw) {
    if (raw.startsWith('//') ||
        raw.contains(r'\') ||
        raw.contains(RegExp(r'[\x00-\x20]'))) {
      throw const FormatException('HLS 列表包含无效路径');
    }
    final uri = parent.resolve(raw);
    final prefix = _origin!.path.replaceFirst(RegExp(r'/+$'), '');
    if (!permits(uri) ||
        (!_isHls(uri) && isLanManifest(uri)) ||
        (prefix.isNotEmpty && !uri.path.startsWith('$prefix/')) ||
        uri.pathSegments.any((segment) =>
            segment == '..' ||
            segment == '.' ||
            segment.contains('/') ||
            segment.contains(r'\'))) {
      throw const FormatException('HLS 列表包含未授权资源');
    }
    return uri;
  }

  void revoke() {
    _revision++;
    _guard?.cancel();
    _guard = null;
    _origin = null;
    _grant = null;
    _lookupInFlight = null;
    _notified = false;
    _tickets.clear();
    _paths.clear();
    unawaited(_bridge?.close(force: true));
    _bridge = null;
    _closeUpstream();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    revoke();
    _secure.close();
  }
}

bool _isHls(Uri uri) => uri.path.toLowerCase().endsWith('.m3u8');

bool isLanManifest(Uri uri) =>
    RegExp(r'\.(?:m3u8?|mpd|ffconcat)$', caseSensitive: false)
        .hasMatch(uri.path);

/// Keep generic containers from opening references. Only the loopback relay's
/// validated HLS path may use nested requests, through FFmpeg's HLS demuxer.
Future<void> protectLanMpv(NativePlayer player, {bool hls = false}) =>
    protectLanMpvOptions(read: player.getProperty, write: player.setProperty,
        hls: hls);

Future<void> protectLanMpvOptions({
  required Future<String> Function(String) read,
  required Future<void> Function(String, String) write,
  bool hls = false,
}) async {
  final values = {
    'access-references': hls ? 'yes' : 'no',
    'autoload-files': 'no',
    // mpv does not register ytdl in builds without Lua. There is no
    // downloader to disable there; still require the two actual safeguards.
    if ((await read('options/ytdl')).trim().isNotEmpty) 'ytdl': 'no',
  };
  await write('options/demuxer-lavf-format', '');
  await write('options/demuxer-lavf-o', '');
  if (hls) {
    await write('options/demuxer-lavf-format', 'hls');
    await write('options/demuxer-lavf-o', 'protocol_whitelist=%8%http,tcp');
    final format = (await read('options/demuxer-lavf-format')).trim();
    final protocols = (await read('options/demuxer-lavf-o')).trim();
    if (format != 'hls' || protocols != 'protocol_whitelist=http,tcp') {
      throw const JellyfinApiException(
          '局域网片源未打开：播放内核不能确认安全的 HLS 设置。');
    }
  }
  for (final entry in values.entries) {
    await write('options/${entry.key}', entry.value);
    if ((await read('options/${entry.key}')).trim() != entry.value) {
      throw JellyfinApiException(
          '局域网片源未打开：播放内核无法确认安全设置（${entry.key}）。');
    }
  }
}

Future<void> openLanMpvMedia(
  NativePlayer engine,
  Media media, {
  required bool Function() sameSource,
  required bool Function() shouldPlay,
}) async {
  final uri = Uri.parse(media.uri);
  if (uri.scheme != 'http' ||
      uri.host != '127.0.0.1' ||
      !uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !RegExp(r'^/media/[a-f0-9]{48}(\.[a-z0-9]+)?$').hasMatch(uri.path) ||
      (media.httpHeaders?.isNotEmpty ?? false)) {
    throw StateError('Invalid protected loopback media');
  }
  await openSingleMpvMedia(engine, media,
      sameSource: sameSource, shouldPlay: shouldPlay, protectedLoopback: true);
}

Future<void> openSingleMpvMedia(
  NativePlayer engine,
  Media media, {
  required bool Function() sameSource,
  required bool Function() shouldPlay,
  bool protectedLoopback = false,
}) async {
  // NativePlayer.open writes a temporary playlist and invokes loadlist,
  // which conflicts with mpv's protected reference policy for the relay.
  // add uses loadfile and retains resume position and media headers for on_load.
  await NativePlayer.lock.synchronized(() async {
    if (!sameSource()) return;
    await engine.stop(synchronized: false);
    if (!sameSource()) return;
    await engine.pause(synchronized: false);
    engine.current = <Media>[];
    await engine.add(media, synchronized: false);
    if (!sameSource()) return;
    final count = await engine.getProperty('playlist-count');
    if (protectedLoopback && count != '1') {
      throw StateError('Native player rejected the loopback media');
    }
    if (!sameSource()) return;
    if (count != '1') {
      throw const FormatException('libmpv 未接受单片加载命令');
    }
    await engine.setProperty('playlist-pos', '0');
    if (!protectedLoopback && sameSource()) {
      final position = await engine.getProperty('playlist-pos');
      if (!sameSource()) return;
      if (position != '0') {
        throw const FormatException('libmpv 未选中原片');
      }
    }
    if (sameSource() && shouldPlay()) {
      await engine.play(synchronized: false);
    }
  });
}

Future<void> clearLanMpvHls(NativePlayer player) async {
  await player.setProperty('options/demuxer-lavf-format', '');
  await player.setProperty('options/demuxer-lavf-o', '');
}

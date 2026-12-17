import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

final mobileLanSessions = Expando<MobileLanHttp>('mobile LAN transport');
final _privateAuthority = RegExp(
    r'^http://((?:0|[1-9][0-9]{0,2})(?:\.(?:0|[1-9][0-9]{0,2})){3})(?::[0-9]{1,5})?(?:/|$)');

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
    final host = _privateAuthority.firstMatch(raw)?.group(1);
    if (allowLanHttp && host == uri.host && isPrivateLanHost(uri.host)) {
      return uri;
    }
  }
  throw const FormatException('请输入 HTTPS 服务器地址，或明确允许可信局域网的私有 IPv4 HTTP 地址。');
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

class MobileLanMedia {
  const MobileLanMedia(this.url, this.headers, {this.relay = false});
  final Uri url;
  final Map<String, String> headers;
  final bool relay;

  static MobileLanMedia resolve(JellyfinApi api, Uri uri,
      {required bool image}) {
    if (uri.scheme == 'https') return MobileLanMedia(uri, api.mediaHeaders);
    final lan = mobileLanSessions[api];
    if (lan == null) throw StateError('局域网 HTTP 未获授权');
    return MobileLanMedia(
        lan.relay(uri, api.mediaHeaders, image: image), const {},
        relay: true);
  }
}

/// Explicit, in-memory authorization for one literal IP:port on the current
/// Android local network. No passwords, tokens or authorization are restored
/// on restart. The two native players receive only opaque loopback URLs.
class MobileLanHttp extends http.BaseClient {
  MobileLanHttp({
    http.Client? secure,
    HttpClient Function()? newUpstream,
    Future<String?> Function(String)? network,
  })  : _secure = secure ?? http.Client(),
        _newUpstream = newUpstream ?? HttpClient.new,
        _bindSocket = newUpstream == null,
        _network = network ?? _androidNetwork;

  static const _channel = MethodChannel('app.jellyfincinema/lan_http');
  static Future<String?> _androidNetwork(String host) =>
      _channel.invokeMethod<String>('network', {'host': host});

  final http.Client _secure;
  final HttpClient Function() _newUpstream;
  final bool _bindSocket;
  Timer? _guard;
  bool _checking = false;
  final Future<String?> Function(String) _network;
  final _random = Random.secure();
  Uri? _origin;
  String? _networkId;
  HttpClient? _upstream;
  IOClient? _client;
  HttpServer? _bridge;
  final _tickets = <String, (Uri, Map<String, String>, bool)>{};
  final _paths = <(Uri, bool), String>{};
  int _revision = 0;
  bool _closed = false;
  static const _singleRange = r'^bytes=(?:[0-9]+-[0-9]*|-[0-9]+)$';

  Future<void> authorize(Uri uri) async {
    revoke();
    if (_closed) throw StateError('此连接已关闭');
    final revision = _revision;
    final target = mobileServer(uri.toString(), allowLanHttp: true);
    if (target.scheme != 'http') return;
    final id = await _network(target.host);
    if (id == null || revision != _revision || _closed) {
      throw const FormatException('此服务器不在当前 Wi-Fi / 网线的可信局域网。');
    }
    final bridge = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (revision != _revision || _closed) {
      await bridge.close(force: true);
      throw StateError('此连接已关闭');
    }
    _bridge = bridge;
    _origin = target;
    _networkId = id;
    final upstream = _upstream = _newUpstream()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 12);
    upstream.findProxy = (_) => 'DIRECT';
    if (_bindSocket) {
      final local = InternetAddress.tryParse(id.split('|').last);
      if (local == null || local.type != InternetAddressType.IPv4) {
        revoke();
        throw const FormatException('当前网络没有可绑定的 IPv4 地址。');
      }
      upstream.connectionFactory = (url, proxyHost, proxyPort) async {
        if (proxyHost != null || proxyPort != null) {
          throw http.ClientException('局域网连接不使用代理');
        }
        await _ensureNetwork(url);
        return Socket.startConnect(InternetAddress(url.host), url.port,
            sourceAddress: local);
      };
    }
    _client = IOClient(upstream);
    _guard = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (_checking || !permits(target)) return;
      _checking = true;
      try {
        await _ensureNetwork(target);
      } catch (_) {
        // Network changes revoke all tickets and close upstream sockets.
      } finally {
        _checking = false;
      }
    });
    bridge.listen((request) => unawaited(_serve(request)));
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
    final id = await _network(uri.host).catchError((Object _) => null);
    if (revision != _revision || id == null || id != _networkId) {
      if (revision == _revision) revoke();
      throw http.ClientException('网络已变更，请重新确认局域网连接');
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.scheme == 'https') {
      request.followRedirects = false;
      return _secure.send(request);
    }
    await _ensureNetwork(request.url);
    request.followRedirects = false;
    final response = await _client!.send(request);
    if (response.statusCode >= 300 &&
        response.statusCode < 400 &&
        response.statusCode != 304) {
      await response.stream.listen((_) {}).cancel();
      throw http.ClientException('局域网 HTTP 不跟随跳转，请使用最终服务器地址');
    }
    return response;
  }

  Uri relay(Uri uri, Map<String, String> headers, {required bool image}) {
    final bridge = _bridge;
    if (bridge == null || !permits(uri)) {
      throw const JellyfinApiException('局域网 HTTP 未获授权或网络已变更，请重新连接。');
    }
    if (!image && isLanManifest(uri)) {
      throw const JellyfinApiException('局域网 HTTP 暂不播放 HLS/DASH，请用原画直放或 HTTPS。');
    }
    final key = (uri, image);
    final existing = _paths[key];
    final ticket = existing ??
        List.generate(24,
                (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'))
            .join();
    _paths[key] = ticket;
    _tickets[ticket] = (uri, Map.unmodifiable(headers), image);
    if (_tickets.length > 3000) {
      _tickets.remove(_tickets.keys.first);
      _paths.remove(_paths.keys.first);
    }
    return Uri.http('127.0.0.1:${bridge.port}', '/media/$ticket');
  }

  Future<void> _serve(HttpRequest request) async {
    final reply = request.response;
    reply.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      final match =
          RegExp(r'^/media/([a-f0-9]{48})$').firstMatch(request.uri.path);
      final entry = match == null ? null : _tickets[match.group(1)];
      if (entry == null ||
          request.uri.hasQuery ||
          request.headers.value(HttpHeaders.hostHeader) !=
              '127.0.0.1:${_bridge?.port}' ||
          request.connectionInfo?.remoteAddress.isLoopback != true ||
          (request.method != 'GET' && request.method != 'HEAD')) {
        reply.statusCode = HttpStatus.notFound;
        return;
      }
      final (uri, headers, image) = entry;
      await _ensureNetwork(uri);
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null && !RegExp(_singleRange).hasMatch(range)) {
        reply.statusCode = HttpStatus.badRequest;
        return;
      }
      final upstream = await _upstream!.openUrl(request.method, uri);
      upstream.followRedirects = false;
      headers.forEach(upstream.headers.set);
      if (range != null) upstream.headers.set(HttpHeaders.rangeHeader, range);
      final response =
          await upstream.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 && response.statusCode != 206) {
        await response.listen((_) {}).cancel();
        reply.statusCode =
            response.statusCode == 416 ? 416 : HttpStatus.badGateway;
        return;
      }
      final type = response.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (image
          ? !type.startsWith('image/') || type == 'image/svg+xml'
          : !type.startsWith('video/') &&
              !type.startsWith('audio/') &&
              type != 'application/octet-stream') {
        await response.listen((_) {}).cancel();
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
      if (response.contentLength >= 0) {
        reply.contentLength = response.contentLength;
      }
      await reply.addStream(response);
    } catch (_) {
      try {
        reply.statusCode = HttpStatus.badGateway;
      } catch (_) {
        // The player may have disconnected after an intentional range seek.
      }
    } finally {
      try {
        await reply.close();
      } catch (_) {}
    }
  }

  void revoke() {
    _revision++;
    _guard?.cancel();
    _guard = null;
    _origin = null;
    _networkId = null;
    _tickets.clear();
    _paths.clear();
    unawaited(_bridge?.close(force: true));
    _bridge = null;
    _client?.close();
    _client = null;
    _upstream?.close(force: true);
    _upstream = null;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    revoke();
    _secure.close();
  }
}

bool isLanManifest(Uri uri) =>
    RegExp(r'\.(?:m3u8?|mpd|ffconcat)$', caseSensitive: false)
        .hasMatch(uri.path);

/// Prohibit containers from opening referenced resources. The proxy also
/// rejects manifests and redirects; this guards player-level indirection.
Future<void> protectLanMpv(NativePlayer player) async {
  for (final option in ['access-references', 'autoload-files', 'ytdl']) {
    await player.setProperty('options/$option', 'no');
    if ((await player.getProperty('options/$option')).trim() != 'no') {
      throw StateError('无法启用安全局域网播放。');
    }
  }
}

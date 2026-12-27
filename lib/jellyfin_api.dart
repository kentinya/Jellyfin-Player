import 'dart:convert';
import 'dart:math';
import 'dart:async';
import 'dart:typed_data';
import 'app_version.dart';
import 'music_lyrics.dart';
import 'track_labels.dart';
import 'video_delivery.dart';
import 'video_segments.dart';
import 'video_trickplay.dart';
import 'package:http/http.dart' as http;

/// A library returned for the authenticated user, in server order.
class JellyfinLibrary {
  static const allSearchTypes = 'Movie,Series,MusicAlbum,Audio,Video';

  const JellyfinLibrary({
    required this.id,
    required this.name,
    this.collectionType = '',
  });
  final String id, name, collectionType;

  bool get isMusic => collectionType == 'music';
  bool get isSeries => collectionType == 'tvshows';
  bool get isMovies => collectionType == 'movies';
  VideoLibraryKind get catalogKind => isMovies
      ? VideoLibraryKind.movie
      : isSeries
          ? VideoLibraryKind.series
          : VideoLibraryKind.mixed;
  VideoLibraryKind get recentKind =>
      isSeries ? VideoLibraryKind.episode : catalogKind;
  String get searchTypes => switch (collectionType) {
    'music' => 'MusicAlbum,Audio',
    'movies' => VideoLibraryKind.movieAndVideo.apiName,
    'tvshows' => VideoLibraryKind.series.apiName,
    _ => allSearchTypes,
  };
}

/// Typed models for Jellyfin's /Users/{id}/Items responses.
class JellyfinItem {
  final String id, name, type;
  final int? year, indexNumber, parentIndexNumber;
  final String? overview, album, artist, seriesId, seriesName, fileName;
  final double? communityRating;
  final bool played;
  final List<String> genres;
  final int playbackPositionTicks;
  final int? runTimeTicks;
  const JellyfinItem({
    required this.id, required this.name, required this.type,
    this.year, this.overview, this.album, this.artist, this.indexNumber,
    this.parentIndexNumber, this.playbackPositionTicks = 0, this.runTimeTicks,
    this.seriesId, this.seriesName, this.fileName, this.communityRating,
    this.genres = const [], this.played = false,
  });

  factory JellyfinItem.fromJson(Map<String, dynamic> json) {
    final userData = json['UserData'];
    final data = userData is Map<String, dynamic> ? userData : <String, dynamic>{};
    final artists = json['Artists'];
    final path = json['Path'] as String?;
    final fileName = path?.split(RegExp(r'[/\\]')).last;
    return JellyfinItem(
      id: (json['Id'] ?? '').toString(),
      name: (json['Name'] ?? '未命名').toString(),
      type: (json['Type'] ?? '').toString(),
      year: (json['ProductionYear'] as num?)?.toInt(),
      overview: json['Overview'] as String?,
      album: json['Album'] as String?,
      artist: artists is List && artists.isNotEmpty ? artists.first.toString() : null,
      seriesId: json['SeriesId']?.toString(),
      seriesName: json['SeriesName']?.toString(),
      fileName: fileName == '' ? null : fileName,
      communityRating: (json['CommunityRating'] as num?)?.toDouble(),
      played: data['Played'] == true,
      genres: (json['Genres'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      indexNumber: (json['IndexNumber'] as num?)?.toInt(),
      parentIndexNumber: (json['ParentIndexNumber'] as num?)?.toInt(),
      playbackPositionTicks: (data['PlaybackPositionTicks'] as num?)?.toInt() ?? 0,
      runTimeTicks: (json['RunTimeTicks'] as num?)?.toInt(),
    );
  }

  bool get playable =>
      type == 'Movie' || type == 'Episode' || type == 'Video' || type == 'Audio';
  bool get isAudio => type == 'Audio';
  bool get hasResume => playable && playbackPositionTicks > 0 &&
      (runTimeTicks == null || playbackPositionTicks < runTimeTicks! * .95);
  Duration get resumeAt => hasResume ? Duration(microseconds: playbackPositionTicks ~/ 10) : Duration.zero;
  String get subtitle {
    switch (type) {
      case 'Movie': return year == null ? '电影' : '电影 · $year';
      case 'Video': return '视频';
      case 'Series': return year == null ? '电视剧' : '电视剧 · $year';
      case 'Season': return '第 ${indexNumber ?? 0} 季';
      case 'Episode': return '第 ${parentIndexNumber ?? 0} 季 · 第 ${indexNumber ?? 0} 集';
      case 'MusicAlbum': return '专辑${year == null ? '' : ' · $year'}';
      case 'Audio': return artist ?? album ?? '音乐';
      default: return type;
    }
  }
}

/// Specials (season zero) are kept distinct; missing numbers sort last.
List<JellyfinItem> sortEpisodes(Iterable<JellyfinItem> items) {
  final result = items.toList();
  result.sort((a, b) {
    final season = (a.parentIndexNumber ?? 999999).compareTo(b.parentIndexNumber ?? 999999);
    if (season != 0) return season;
    final episode = (a.indexNumber ?? 999999).compareTo(b.indexNumber ?? 999999);
    if (episode != 0) return episode;
    final name = a.name.compareTo(b.name);
    return name != 0 ? name : a.id.compareTo(b.id);
  });
  return result;
}

enum JellyfinFailureKind { network, timeout, unauthorized, server, invalidResponse }

class JellyfinApiException implements Exception {
  final String message;
  final JellyfinFailureKind kind;
  final int? statusCode;
  const JellyfinApiException(this.message,
      {this.kind = JellyfinFailureKind.server, this.statusCode});
  bool get isAuthenticationFailure => kind == JellyfinFailureKind.unauthorized;
  bool get isRetryable => kind == JellyfinFailureKind.network ||
      kind == JellyfinFailureKind.timeout ||
      (statusCode != null && {429, 502, 503, 504}.contains(statusCode));
  @override
  String toString() => message;
}

/// Preserve the optional server code independently of the client-facing text.
class JellyfinPlaybackInfoException extends JellyfinApiException {
  const JellyfinPlaybackInfoException(super.message, {this.errorCode});
  final String? errorCode;
}

/// PlaybackInfo returned no authorized delivery URL.
class JellyfinNoPlaybackPath extends JellyfinPlaybackInfoException {
  const JellyfinNoPlaybackPath(super.message, {super.errorCode});
}

class JellyfinApi {
  final http.Client _client;
  final bool _ownsClient;
  final String deviceLabel;
  String _deviceId;
  String get deviceId => _deviceId;
  int _sessionEpoch = 0;

  /// Supplies the stable installation identity before the first server call.
  void useStoredDeviceId(String value) {
    if (_base != null) throw StateError('Device identity already in use');
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(value)) {
      throw const FormatException('设备标识格式无效');
    }
    _deviceId = value;
  }

  /// Called at most once for a current authenticated request returning HTTP 401.
  void Function()? onSessionExpired;
  Uri? _base;
  String? token, userId;
  String? serverName, username;

  JellyfinApi({http.Client? client, String? deviceId,
    this.deviceLabel = 'Windows Desktop'})
      : _client = client ?? http.Client(),
        _ownsClient = true,
        _deviceId = deviceId ?? _generateDeviceId();

  JellyfinApi._connection(this._client, this._deviceId, this.deviceLabel,
      this._ownsClient);

  /// Start a separate session with the same installation identity. Without
  /// an explicit transport, the calling app must keep the original client alive.
  JellyfinApi newConnection({http.Client? client}) =>
      JellyfinApi._connection(client ?? _client, _deviceId, deviceLabel,
          client != null);

  static String _generateDeviceId() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  String get baseUrl => _base?.toString().replaceFirst(RegExp(r'/$'), '') ?? '';

  void setServer(String input) {
    final value = input.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(value);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('服务器地址应为 http(s)://主机:端口，支持反向代理路径');
    }
    if (_base != uri) {
      logout();
      _base = uri;
    }
  }

  Uri endpoint(String path, [Map<String, String>? query]) {
    final base = _base;
    if (base == null) throw StateError('尚未设置服务器地址');
    final prefix = base.path.replaceAll(RegExp(r'/+$'), '');
    return base.replace(path: '$prefix/${path.replaceFirst(RegExp(r"^/+"), "")}',
        queryParameters: query);
  }

  /// Jellyfin 10.11+/12 reads client identity from the standard Authorization
  /// header. The legacy X-Emby-Authorization header is ignored when legacy
  /// authorization is disabled, leaving AuthenticationRequest.App null.
  ///
  /// Keep the token in the same MediaBrowser header so authenticated requests
  /// also work when legacy X-Emby-Token support is disabled.
  String get _authorizationHeader => _clientIdentity(includeToken: true);

  String _clientIdentity({required bool includeToken}) => 'MediaBrowser ${[
    'Client="Jellyfin Cinema"',
    'Device="$deviceLabel"',
    'DeviceId="$deviceId"',
    'Version="$appVersion"',
    if (includeToken && token != null) 'Token="$token"',
  ].join(', ')}';

  Map<String, String> get headers => {
    'Accept': 'application/json',
    'Authorization': _authorizationHeader,
  };

  /// Headers for image and media requests; avoid forcing a JSON Accept type.
  Map<String, String> get mediaHeaders => {
    'Authorization': _authorizationHeader,
  };

  /// GET is safe to retry. POST requests (login, playback events, etc.) are
  /// never retried automatically, preventing duplicate side effects.
  Future<Map<String, dynamic>> _request(String path, {Map<String, String>? query,
      Map<String, dynamic>? payload}) async {
    final uri = endpoint(path, query);
    final sessionAtRequest = _sessionEpoch;
    final tokenAtRequest = token;
    final authenticating = path == 'Users/AuthenticateByName';
    final requestHeaders = authenticating
        ? {...headers, 'Authorization': _clientIdentity(includeToken: false)}
        : headers;
    final maxAttempts = payload == null ? 3 : 1;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (sessionAtRequest != _sessionEpoch) {
        throw const JellyfinApiException('登录会话已切换，请重试');
      }
      http.Response response;
      try {
        response = await (payload == null
            ? _client.get(uri, headers: requestHeaders)
            : _client.post(uri, headers: {...requestHeaders, 'Content-Type': 'application/json'},
                body: jsonEncode(payload)))
            .timeout(const Duration(seconds: 15));
      } on TimeoutException {
        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
          continue;
        }
        throw const JellyfinApiException('服务器连接超时，请稍后重试',
            kind: JellyfinFailureKind.timeout);
      } catch (error) {
        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
          continue;
        }
        throw JellyfinApiException('无法连接服务器，请检查网络、地址或证书：$error',
            kind: JellyfinFailureKind.network);
      }
      if (response.statusCode == 401) {
        if (!authenticating && tokenAtRequest != null &&
            sessionAtRequest == _sessionEpoch && token == tokenAtRequest &&
            onSessionExpired != null) {
          logout();
          onSessionExpired?.call();
        }
        throw const JellyfinApiException('认证失败或登录已失效',
            kind: JellyfinFailureKind.unauthorized, statusCode: 401);
      }
      if (response.statusCode == 403) {
        throw const JellyfinApiException('服务器或反向代理拒绝了请求（HTTP 403）',
            statusCode: 403);
      }
      if (sessionAtRequest != _sessionEpoch) {
        throw const JellyfinApiException('登录会话已切换，请重试');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (attempt < maxAttempts &&
            {429, 502, 503, 504}.contains(response.statusCode)) {
          await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
          continue;
        }
        throw JellyfinApiException('服务器请求失败：HTTP ${response.statusCode}',
            statusCode: response.statusCode);
      }
      final bytes = response.bodyBytes;
      if (bytes.isEmpty) return {};
      try {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        // The raw body may contain tokens or proxy details; never echo it.
      }
      final type = response.headers['content-type']?.split(';').first.trim().toLowerCase();
      throw JellyfinApiException(
          type == 'text/html'
              ? '服务器返回了网页，而不是 Jellyfin 接口数据（HTTP ${response.statusCode}）。请检查反向代理是否将接口请求改写为网页。'
              : '已连到服务器，但响应不是有效的 UTF-8 JSON（HTTP ${response.statusCode}）。请检查 Jellyfin 接口或反向代理的响应编码。',
          kind: JellyfinFailureKind.invalidResponse, statusCode: response.statusCode);
    }
    throw StateError('Unexpected request retry state');
  }

  /// Restore a previously saved token; caller must verify it by fetching data.
  void restoreSession({required String serverUrl, required String savedToken,
      required String savedUserId, required String savedUsername,
      String? savedServerName}) {
    setServer(serverUrl);
    if (savedToken.isEmpty || savedUserId.isEmpty) {
      throw const FormatException('保存的会话信息不完整');
    }
    _sessionEpoch++;
    token = savedToken;
    userId = savedUserId;
    username = savedUsername;
    serverName = savedServerName ?? Uri.parse(baseUrl).host;
  }

  Future<void> login(String user, String password) async {
    final data = await _request('Users/AuthenticateByName',
        payload: {'Username': user, 'Pw': password});
    final receivedToken = data['AccessToken'] as String?;
    final receivedUser = data['User'];
    final id = receivedUser is Map<String, dynamic> ? receivedUser['Id'] as String? : null;
    if (receivedToken == null || id == null) {
      throw const FormatException('登录响应缺少 AccessToken 或 User.Id');
    }
    _sessionEpoch++;
    token = receivedToken;
    userId = id;
    username = user;
    serverName = (data['ServerName'] as String?) ?? Uri.parse(baseUrl).host;
  }

  Future<QuickConnectChallenge> beginQuickConnect() async {
    final base = _base;
    if (base == null) throw StateError('请先填写服务器地址');
    Map<String, dynamic> data;
    try {
      data = await _quickConnectRequest(base, 'QuickConnect/Initiate',
          payload: const {});
    } on JellyfinApiException catch (e) {
      if (e.statusCode == 405) {
        // Older Jellyfin accepted only GET; never retry an ambiguous POST.
        data = await _quickConnectRequest(base, 'QuickConnect/Initiate');
      } else if (e.statusCode == 401 || e.statusCode == 403) {
        throw const JellyfinApiException('服务器未启用快速连接，请使用账号密码登录');
      } else if (e.statusCode == 404) {
        throw const JellyfinApiException('此服务器不支持快速连接，请使用账号密码登录');
      } else {
        rethrow;
      }
    }
    final code = data['Code'];
    final secret = data['Secret'];
    if (code is! String || !RegExp(r'^[A-Za-z0-9]{6}$').hasMatch(code) ||
        secret is! String || secret.isEmpty) {
      throw const JellyfinApiException('服务器未返回有效的快速连接码',
          kind: JellyfinFailureKind.invalidResponse);
    }
    return QuickConnectChallenge._(base, code, secret);
  }

  Future<bool> isQuickConnectApproved(QuickConnectChallenge challenge) async {
    try {
      final data = await _quickConnectRequest(challenge._server,
          'QuickConnect/Connect', query: {'secret': challenge._secret});
      final approved = data['Authenticated'];
      if (approved is bool) return approved;
      throw const JellyfinApiException('服务器返回了无效的授权状态',
          kind: JellyfinFailureKind.invalidResponse);
    } on JellyfinApiException catch (e) {
      if (e.statusCode == 404) {
        throw const JellyfinApiException('连接码已失效，请重新生成');
      }
      if (e.statusCode == 401 || e.statusCode == 403) {
        throw const JellyfinApiException('服务器不再允许快速连接，请改用账号密码');
      }
      rethrow;
    }
  }

  /// Return the credentials to the caller without changing the current
  /// session. The dialog can be cancelled while the request is outstanding.
  Future<QuickConnectCredentials> redeemQuickConnect(QuickConnectChallenge challenge) async {
    final data = await _quickConnectRequest(challenge._server,
        'Users/AuthenticateWithQuickConnect', payload: {'Secret': challenge._secret});
    final access = data['AccessToken'];
    final user = data['User'];
    final id = user is Map ? user['Id'] : null;
    final name = user is Map ? user['Name'] : null;
    if (access is! String || access.isEmpty || id is! String || id.isEmpty ||
        name is! String || name.isEmpty) {
      throw const JellyfinApiException('快速连接返回的账号信息不完整，请重新生成连接码',
          kind: JellyfinFailureKind.invalidResponse);
    }
    return QuickConnectCredentials._(challenge._server, access, id, name);
  }

  void acceptQuickConnect(QuickConnectCredentials credentials) {
    if (_base != credentials._server) {
      throw const JellyfinApiException('服务器地址已更改，请重新发起快速连接');
    }
    restoreSession(serverUrl: credentials._server.toString(),
        savedToken: credentials._token, savedUserId: credentials._id,
        savedUsername: credentials._name);
  }

  Future<Map<String, dynamic>> _quickConnectRequest(Uri base, String path, {
    Map<String, String>? query, Map<String, dynamic>? payload,
  }) async {
    if (_base != base) {
      throw const JellyfinApiException('服务器地址已更改，请重新发起快速连接');
    }
    final request = http.Request(payload == null ? 'GET' : 'POST', endpoint(path, query))
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': _clientIdentity(includeToken: false),
        'Accept': 'application/json',
        'Cache-Control': 'no-store',
      });
    if (payload != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(payload);
    }
    final http.Response response;
    try {
      response = await _client.send(request).then(http.Response.fromStream)
          .timeout(const Duration(seconds: 8));
    } on TimeoutException {
      throw const JellyfinApiException('连接超时，请检查服务器',
          kind: JellyfinFailureKind.timeout);
    } catch (_) {
      // A transport error can contain the polling URL (and its secret).
      throw const JellyfinApiException('无法连接服务器，请检查网络或证书',
          kind: JellyfinFailureKind.network);
    }
    if (_base != base) {
      throw const JellyfinApiException('服务器地址已更改，请重新发起快速连接');
    }
    final status = response.statusCode;
    if (status >= 300 && status < 400) {
      throw const JellyfinApiException('快速连接不跟随跳转，请填写服务器的最终地址');
    }
    if (status < 200 || status >= 300) {
      throw JellyfinApiException('快速连接请求失败（HTTP $status）', statusCode: status);
    }
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      // Ignore the response body; it can include a temporary credential.
    }
    throw const JellyfinApiException('服务器返回了无法解析的快速连接数据',
        kind: JellyfinFailureKind.invalidResponse);
  }

  Future<List<JellyfinLibrary>> fetchLibraries() async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final options = {'IncludeExternalContent': 'false', 'IncludeHidden': 'false'};
    Map<String, dynamic> result;
    try {
      result = await _request('UserViews', query: {'UserId': id, ...options});
    } on JellyfinApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      result = await _request('Users/$id/Views', query: options);
    }
    final raw = result['Items'];
    if (raw is! List) {
      throw const JellyfinApiException('服务器未返回媒体库列表',
          kind: JellyfinFailureKind.invalidResponse);
    }
    final seen = <String>{};
    final libraries = <JellyfinLibrary>[];
    for (final view in raw.whereType<Map<String, dynamic>>()) {
      final id = view['Id'];
      final name = view['Name'];
      final type = (view['CollectionType'] ?? '').toString().trim().toLowerCase();
      if (id is! String || id.isEmpty ||
          name is! String || name.trim().isEmpty ||
          view['IsFolder'] == false ||
          const {'livetv', 'channels', 'playlists', 'boxsets'}.contains(type) ||
          !seen.add(id)) {
        continue;
      }
      libraries.add(JellyfinLibrary(id: id, name: name, collectionType: type));
    }
    return libraries;
  }

  /// Server-side search so results are not limited to the initial 500 items.
  /// Returns an explicit page; the caller controls incremental loading.
  Future<SearchPage> searchItems(String term, {
      String types = JellyfinLibrary.allSearchTypes,
      int startIndex = 0, int limit = 48, String? parentId,
      bool includeFileName = false}) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final query = term.trim();
    if (query.isEmpty) return const SearchPage(items: [], total: 0);
    if (startIndex < 0 || limit < 1 || limit > 100) {
      throw ArgumentError('无效的搜索分页参数');
    }
    final itemId = _itemIdSearch.firstMatch(query)?.group(1)
        ?.replaceAll('-', '').toLowerCase();
    final result = await _request('Users/$id/Items', query: {
      if (itemId == null) 'SearchTerm': query else 'Ids': itemId,
      if (parentId != null) 'ParentId': parentId,
      'Recursive': 'true',
      'IncludeItemTypes': types,
      'StartIndex': '$startIndex',
      'Limit': '$limit',
      'EnableUserData': 'true',
      'Fields': 'Overview,ProductionYear,RunTimeTicks,Genres'
          '${includeFileName ? ',Path' : ''}',
      'EnableTotalRecordCount': 'true',
    });
    final items = _itemsFromResponse(result);
    if (itemId != null) {
      final acceptedTypes = types.split(',').toSet();
      final exact = items.where((item) =>
          item.id.replaceAll('-', '').toLowerCase() == itemId &&
          acceptedTypes.contains(item.type)).take(1).toList();
      return SearchPage(items: exact, total: exact.length);
    }
    return SearchPage(items: items, total: (result['TotalRecordCount'] as num?)?.toInt());
  }

  static final _itemIdSearch = RegExp(
    r'^id:\s*([a-f0-9]{32}|[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$',
    caseSensitive: false,
  );

  Future<JellyfinItem> fetchItem(String itemId) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final data = await _request('Items/${Uri.encodeComponent(itemId)}',
        query: {'userId': id});
    return JellyfinItem.fromJson(data);
  }

  Future<List<JellyfinItem>> fetchItems({String types = 'Movie,Series,MusicAlbum',
      String? parentId, int limit = 500}) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final query = <String, String>{
      'Recursive': parentId == null ? 'true' : 'false',
      'Fields': 'Overview,ProductionYear,RunTimeTicks,ParentId,Genres',
      'SortBy': types == 'Audio' ? 'IndexNumber' : types == 'Episode' ? 'IndexNumber' : 'SortName',
      'SortOrder': 'Ascending',
      'Limit': '$limit',
      'EnableUserData': 'true',
      if (types.isNotEmpty) 'IncludeItemTypes': types,
      if (parentId != null) 'ParentId': parentId,
    };
    final data = await _request('Users/$id/Items', query: query);
    return ((data['Items'] as List<dynamic>?) ?? [])
        .whereType<Map<String, dynamic>>()
        .map(JellyfinItem.fromJson)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  /// Scoped, server-sorted pages rather than filtering the first mixed 500 items.
  Future<SearchPage> fetchVideoLibraryPage({
    required VideoLibraryKind kind,
    String? parentId,
    VideoLibraryOrder order = VideoLibraryOrder.title,
    int startIndex = 0,
    int limit = 48,
    bool? played,
    String? genreId,
    bool count = true,
  }) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    if (startIndex < 0 || limit < 1 || limit > 100) {
      throw ArgumentError('无效的影视分页参数');
    }
    final result = await _request('Users/$id/Items', query: {
      'Recursive': 'true',
      'IncludeItemTypes': kind.apiName,
      if (parentId != null) 'ParentId': parentId,
      'SortBy': order.sortBy,
      'SortOrder': order.sortOrder,
      'StartIndex': '$startIndex',
      'Limit': '$limit',
      'EnableUserData': 'true',
      'EnableTotalRecordCount': '$count',
      'Fields': 'Overview,ProductionYear,RunTimeTicks,Genres',
      if ((kind == VideoLibraryKind.movie || kind == VideoLibraryKind.movieAndVideo) &&
          played != null)
        'IsPlayed': '$played',
      if ((kind == VideoLibraryKind.movie || kind == VideoLibraryKind.movieAndVideo) &&
          genreId != null)
        'GenreIds': genreId,
      if (kind == VideoLibraryKind.episode)
        'IsMissing': 'false',
    });
    final raw = result['Items'];
    if (raw is! List) {
      throw const JellyfinApiException('服务器未返回影视列表',
        kind: JellyfinFailureKind.invalidResponse);
    }
    return SearchPage(
      items: _itemsFromResponse(result)
          .where((item) => kind.types.contains(item.type)).toList(),
      total: count ? (result['TotalRecordCount'] as num?)?.toInt() : null,
      receivedCount: raw.length,
    );
  }

  Future<List<JellyfinItem>> fetchMovieGenres({String? parentId}) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final result = await _request('Genres', query: {
      'UserId': id,
      'IncludeItemTypes': 'Movie',
      if (parentId != null) 'ParentId': parentId,
      'SortBy': 'SortName',
      'SortOrder': 'Ascending',
      'EnableImages': 'false',
    });
    return _itemsFromResponse(result);
  }

  /// Original source metadata without playback negotiation or a stream URL.
  Future<List<PlaybackPlan>> fetchMediaSpecifications(JellyfinItem item) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final data = await _request(
      'Items/${Uri.encodeComponent(item.id)}/PlaybackInfo',
      query: {'UserId': id},
    );
    final raw = data['MediaSources'];
    if (raw is! List) {
      throw const JellyfinApiException('服务器未返回媒体规格',
        kind: JellyfinFailureKind.invalidResponse);
    }
    return [
      for (final source in raw.whereType<Map<String, dynamic>>())
        if (source['Id'] is String && (source['Id'] as String).isNotEmpty)
          PlaybackPlan(
            item: item,
            mediaSourceId: source['Id'] as String,
            name: source['Name']?.toString() ?? '默认媒体源',
            container: source['Container']?.toString(),
            bitrate: (source['Bitrate'] as num?)?.toInt(),
            sizeBytes: _asInt(source['Size']),
            runTimeTicks: _asInt(source['RunTimeTicks']),
            tracks: (source['MediaStreams'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(MediaTrackInfo.fromJson)
                .toList(growable: false),
          ),
    ];
  }

  /// Browse music independently of the mixed, capped home listing.
  Future<SearchPage> fetchMusicPage({required String type, String? parentId,
      int startIndex = 0, int limit = 60}) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    if (!const {'MusicAlbum', 'Audio'}.contains(type) ||
        startIndex < 0 || limit < 1 || limit > 100) {
      throw ArgumentError('无效的音乐分页参数');
    }
    final data = await _request('Users/$id/Items', query: {
      'Recursive': 'true',
      'IncludeItemTypes': type,
      if (parentId != null) 'ParentId': parentId,
      'SortBy': 'SortName',
      'SortOrder': 'Ascending',
      'StartIndex': '$startIndex',
      'Limit': '$limit',
      'EnableTotalRecordCount': 'true',
      'EnableUserData': 'true',
    });
    final raw = data['Items'];
    if (raw is! List) {
      throw const JellyfinApiException('服务器未返回音乐列表',
          kind: JellyfinFailureKind.invalidResponse);
    }
    return SearchPage(
      items: _itemsFromResponse(data).where((item) => item.type == type).toList(),
      total: (data['TotalRecordCount'] as num?)?.toInt(),
      receivedCount: raw.length,
    );
  }

  List<JellyfinItem> _itemsFromResponse(Map<String, dynamic> response) =>
      (response['Items'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(JellyfinItem.fromJson)
          .where((item) => item.id.isNotEmpty)
          .toList();

  /// Resume list is server-side, so episodes absent from the initial library
  /// query can still appear on the dashboard.
  Future<List<JellyfinItem>> fetchResume({int limit = 24, String? parentId}) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final data = await _request('Users/$id/Items/Resume', query: {
      'Limit': '$limit', 'Recursive': 'true', 'IncludeItemTypes': 'Movie,Episode',
      if (parentId != null) 'ParentId': parentId,
      'Fields': 'Overview,Genres,RunTimeTicks,ProductionYear',
    });
    return _itemsFromResponse(data);
  }

  Future<List<JellyfinItem>> fetchNextUp({String? seriesId, String? parentId, int limit = 24}) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final data = await _request('Shows/NextUp', query: {
      'UserId': id, 'Limit': '$limit', 'EnableUserData': 'true',
      'Fields': 'Overview,Genres,RunTimeTicks,ProductionYear',
      if (seriesId != null) 'SeriesId': seriesId,
      if (parentId != null) 'ParentId': parentId,
    });
    return _itemsFromResponse(data);
  }

  Future<TrickplayPreviewSource?> fetchTrickplay(
      String itemId, String mediaSourceId) async {
    final id = userId;
    final guid = RegExp(r'^[0-9a-fA-F-]{32,36}$');
    if (id == null || token == null ||
        !guid.hasMatch(itemId) || !guid.hasMatch(mediaSourceId)) {
      return null;
    }
    final requestHeaders = headers;
    final capturedBase = baseUrl;
    try {
      final response = await _client.get(
          endpoint('Users/$id/Items/$itemId', {'Fields': 'Trickplay'}),
          headers: requestHeaders).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final layout = data is Map
          ? TrickplayLayout.fromItem(data['Trickplay'], mediaSourceId)
          : null;
      if (layout == null) return null;
      if (baseUrl != capturedBase || headers['Authorization'] != requestHeaders['Authorization']) return null;
      final prefix = endpoint('Videos/$itemId/TrickPlay/${layout.width}');
      Future<Uint8List?> load(int sheet) async {
        if (headers['Authorization'] != requestHeaders['Authorization'] ||
            baseUrl != capturedBase) {
          return null;
        }
        final uri = prefix.replace(path: '${prefix.path}/$sheet.jpg',
            queryParameters: {'MediaSourceId': mediaSourceId});
        try {
          final tile = await _client.get(uri, headers: requestHeaders)
              .timeout(const Duration(seconds: 5));
          final bytes = tile.bodyBytes;
          if (tile.statusCode != 200 || bytes.length < 3 ||
              bytes.length > 6 * 1024 * 1024 ||
              bytes[0] != 255 || bytes[1] != 216 || bytes[2] != 255) {
            return null;
          }
          return bytes;
        } catch (_) {
          return null;
        }
      }
      return TrickplayPreviewSource(layout, load);
    } catch (_) {
      return null;
    }
  }

  /// Optional item-scoped metadata. Older servers and unavailable providers
  /// quietly leave playback unchanged. Do not retry or delay playback for it.
  Future<List<VideoSegment>> fetchVideoSegments(String itemId) async {
    if (token == null || !RegExp(r'^[0-9a-fA-F-]{32,36}$').hasMatch(itemId)) return const [];
    try {
      final response = await _client.get(endpoint('MediaSegments/$itemId'),
          headers: headers).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return const [];
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data is Map ? VideoSegment.parse(data['Items'], itemId) : const [];
    } catch (_) {
      return const [];
    }
  }

  /// All accessible episodes, including other seasons. Paginate to avoid
  /// truncating long-running series, and keep server order only as a tie-breaker.
  Future<List<JellyfinItem>> fetchSeriesEpisodes(String seriesId) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final episodes = <JellyfinItem>[];
    final seen = <String>{};
    const pageSize = 200;
    for (var offset = 0; ; offset += pageSize) {
      final response = await _request('Shows/$seriesId/Episodes', query: {
        'UserId': id, 'StartIndex': '$offset', 'Limit': '$pageSize',
        'EnableUserData': 'true', 'EnableTotalRecordCount': 'true',
        'Fields': 'Overview,RunTimeTicks,ParentId',
      });
      final page = _itemsFromResponse(response);
      final newItems = page.where((item) => seen.add(item.id)).toList();
      episodes.addAll(newItems.where((item) => item.type == 'Episode'));
      final total = (response['TotalRecordCount'] as num?)?.toInt();
      if (page.length < pageSize || newItems.isEmpty ||
          (total != null && offset + page.length >= total)) {
        break;
      }
    }
    return sortEpisodes(episodes);
  }

  /// Returns the next episode in season/episode order, irrespective of
  /// whether episodes are displayed on the root dashboard.
  Future<JellyfinItem?> fetchNextEpisode(JellyfinItem current) async {
    final seriesId = current.seriesId;
    if (current.type != 'Episode' || seriesId == null) return null;
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    final data = await _request('Shows/$seriesId/Episodes', query: {
      'UserId': id, 'AdjacentTo': current.id, 'Fields': 'Overview,RunTimeTicks',
      'Limit': '10',
    });
    final episodes = _itemsFromResponse(data);
    // AdjacentTo is not guaranteed to return only later episodes.
    final currentSeason = current.parentIndexNumber ?? -1;
    final currentIndex = current.indexNumber ?? -1;
    for (final episode in episodes) {
      if (episode.id == current.id) continue;
      final season = episode.parentIndexNumber ?? -1;
      final index = episode.indexNumber ?? -1;
      if (season > currentSeason || (season == currentSeason && index > currentIndex)) {
        return episode;
      }
    }
    return null;
  }

  Future<List<MusicLyricLine>> fetchMusicLyrics(String itemId) async {
    if (userId == null || token == null) throw StateError('请先登录');
    try {
      return MusicLyricLine.parse(await _request(
        'Audio/${Uri.encodeComponent(itemId)}/Lyrics',
      ));
    } on JellyfinApiException catch (error) {
      if (error.statusCode == 404) return const [];
      rethrow;
    }
  }

  Future<JellyfinItem> fetchDetail(String itemId) async {
    final id = userId;
    if (id == null || token == null) throw StateError('请先登录');
    return JellyfinItem.fromJson(await _request('Users/$id/Items/$itemId',
      query: {'EnableUserData': 'true'}));
  }

  Future<List<JellyfinItem>> children(JellyfinItem parent) async {
    final types = switch (parent.type) {
      'Series' => 'Season',
      'Season' => 'Episode',
      'MusicAlbum' => 'Audio',
      _ => '',
    };
    return fetchItems(types: types, parentId: parent.id);
  }

  Uri imageUrl(String id, {int width = 450}) => endpoint(
      'Items/$id/Images/Primary', {'maxWidth': '$width', 'quality': '85'});

  /// An optional account image, through the same authenticated transport as
  /// the rest of the session. Missing avatars must not invalidate a login.
  Future<Uint8List?> fetchCurrentUserAvatar({Future<void>? abortTrigger}) async {
    final id = userId;
    if (id == null || token == null) return null;
    final epoch = _sessionEpoch;
    try {
      final uri = endpoint('Users/$id/Images/Primary', {
        'maxWidth': '128',
        'maxHeight': '128',
        'quality': '85',
      });
      final bytes = await _readAvatar(uri, abortTrigger);
      return epoch == _sessionEpoch ? bytes : null;
    } catch (_) {
      return null; // The UI supplies a local fallback.
    }
  }

  Future<Uint8List?> _readAvatar(Uri uri, Future<void>? abortTrigger) async {
    const limit = 1024 * 1024;
    final request = http.AbortableRequest('GET', uri, abortTrigger: abortTrigger)
      ..followRedirects = false
      ..headers.addAll(mediaHeaders);
    final response = await _client.send(request);
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > limit ||
        response.headers['content-type']?.toLowerCase().startsWith('image/') !=
            true) {
      response.stream.listen((_) {}).cancel().ignore();
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > limit) return null;
      bytes.add(chunk);
    }
    return bytes.isEmpty ? null : bytes.takeBytes();
  }

  Uri backdropUrl(String id, {int width = 1280}) => endpoint(
      'Items/$id/Images/Backdrop/0', {'maxWidth': '$width', 'quality': '85'});

  /// Convenience URL for a static stream. Playback should use negotiateSources().
  Uri streamUrl(JellyfinItem item) => item.isAudio
      ? endpoint('Audio/${item.id}/stream', {'static': 'true'})
      : endpoint('Videos/${item.id}/stream', {'static': 'true'});

  /// Accept only same-origin URLs for media returned by the server. For
  /// relative paths, preserve reverse-proxy prefixes without duplicating them.
  Uri resolveMediaUrl(String raw) {
    final base = _base;
    if (base == null) throw StateError('尚未设置服务器地址');
    final parsed = Uri.parse(raw);
    if (parsed.userInfo.isNotEmpty || parsed.hasFragment ||
        (parsed.hasAuthority && (parsed.scheme != base.scheme ||
            parsed.host != base.host || parsed.port != base.port))) {
      throw const JellyfinApiException('服务器返回了不可信任的跨站播放地址');
    }
    if (parsed.hasAuthority) return parsed;
    if (raw.startsWith('//') || parsed.scheme.isNotEmpty ||
        parsed.path.contains(r'\')) {
      throw const JellyfinApiException('服务器返回了无效的媒体地址');
    }
    final prefix = base.path.replaceAll(RegExp(r'/+$'), '');
    final path = prefix.isNotEmpty &&
        (parsed.path == prefix || parsed.path.startsWith('$prefix/'))
        ? parsed.path : '$prefix/${parsed.path.replaceFirst(RegExp(r"^/+"), "")}';
    return base.replace(path: path, query: parsed.query.isEmpty ? null : parsed.query);
  }

  /// Fetch every source so that users can choose the edition / bitrate.
  /// Source selection stays explicit; switching to a transcode URL is possible
  /// only when the server returns that URL.
  /// Re-read the server's current progress before playback; dashboard items may be stale.
  Future<JellyfinItem> refreshPlaybackItem(JellyfinItem item) async {
    try {
      final latest = await fetchDetail(item.id);
      return latest.id == item.id && latest.playable ? latest : item;
    } on JellyfinApiException {
      return item;
    }
  }

  Future<List<PlaybackPlan>> negotiateSources(JellyfinItem item, {
      bool forceVideoTranscode = false, bool directPlayOnly = false,
      bool allowAudioStreamCopy = true, Duration? startAt, int? maxStreamingBitrate,
      Map<String, Object?>? deviceProfile, String? mediaSourceId,
      int? audioStreamIndex, int? subtitleStreamIndex,
      bool serverPathOnly = false, bool preferDirectWithEmbeddedPgs = false,
      bool preferLocalSubtitles = false,
      bool retryOriginalNegotiation = true,
      void Function(List<PlaybackPlan>)? onSourceMetadata,
      Future<Map<String, Object?>?> Function(List<MediaTrackInfo>)? scopedOriginalProfile}) async {
    if ((audioStreamIndex != null || subtitleStreamIndex != null) &&
        (mediaSourceId == null || mediaSourceId.isEmpty)) {
      throw ArgumentError('轨道编号必须与具体媒体源一起请求');
    }
    if (maxStreamingBitrate != null && maxStreamingBitrate <= 0) {
      throw ArgumentError.value(maxStreamingBitrate, 'maxStreamingBitrate');
    }
    if (directPlayOnly && (forceVideoTranscode || serverPathOnly)) {
      throw ArgumentError('强制原画不能请求服务器转码');
    }
    const noDirectSource =
        '强制原画：Jellyfin 没有返回可直放的版本。可换用支持直放的版本，或关闭强制原画后重试。';
    final cap = maxStreamingBitrate;
    final noSmoothSource = cap == null ? null
        : '流畅优先：Jellyfin 未提供符合 ${cap / 1000000} Mbps 目标的可播版本。可切回原画优先重试。';
    final currentUser = userId;
    if (currentUser == null || token == null) throw StateError('请先登录');
    final result = await _request('Items/${item.id}/PlaybackInfo',
      query: {'UserId': currentUser,
        'StartTimeTicks': '${durationTicks(startAt ?? item.resumeAt)}',
        'IsPlayback': 'true',
        if (cap != null) 'MaxStreamingBitrate': '$cap',
      },
      payload: {
        if (cap != null) 'MaxStreamingBitrate': cap,
        if (mediaSourceId != null) 'MediaSourceId': mediaSourceId,
        if (audioStreamIndex != null) 'AudioStreamIndex': audioStreamIndex,
        if (subtitleStreamIndex != null) 'SubtitleStreamIndex': subtitleStreamIndex,
        'EnableDirectPlay': !forceVideoTranscode && !serverPathOnly,
        'EnableDirectStream': !forceVideoTranscode && !directPlayOnly && !serverPathOnly,
        'EnableTranscoding': !directPlayOnly,
        'AllowVideoStreamCopy': !forceVideoTranscode,
        'AllowAudioStreamCopy': allowAudioStreamCopy,
        'DeviceProfile': deviceProfile ?? {
          'Name': 'Jellyfin Cinema · media_kit/libmpv',
          'MaxStreamingBitrate': cap ?? 200000000,
          'MaxStaticBitrate': cap ?? 200000000,
          'DirectPlayProfiles': [
            {
              'Type': 'Video',
              'Container': 'mkv,mp4,m4v,mov,webm,avi,ts,m2ts,mpeg,mpg,ogv,wmv,flv',
              'VideoCodec': 'h264,hevc,av1,vp9,vp8,mpeg2video,mpeg4,vc1,wmv3,prores,ffv1',
              'AudioCodec': 'aac,ac3,eac3,truehd,dts,dca,flac,opus,vorbis,mp3,alac,pcm_s16le,pcm_s24le,pcm_s32le',
            },
            {
              'Type': 'Audio',
              'Container': 'mp3,flac,ogg,opus,m4a,aac,wav,ape,alac,wma',
              'AudioCodec': 'aac,ac3,eac3,truehd,dts,dca,flac,opus,vorbis,mp3,alac,pcm_s16le,pcm_s24le,pcm_s32le',
            },
          ],
          'CodecProfiles': [
            {
              'Type': 'Video',
              'Codec': 'hevc',
              'Conditions': [
                {
                  'Condition': 'EqualsAny',
                  'Property': 'VideoProfile',
                  'Value': 'main|main 10',
                },
                {
                  'Condition': 'EqualsAny',
                  'Property': 'VideoRangeType',
                  // Jellyfin signals P7 separately from P8.1. Let it
                  // negotiate the unmodified source for bundled libmpv.
                  'Value': 'SDR|DOVIWithSDR|HLG|DOVIWithHLG|HDR10|HDR10Plus|'
                      'DOVIWithHDR10|DOVIWithHDR10Plus|DOVI|'
                      'DOVIWithEL|DOVIWithELHDR10Plus',
                },
              ],
            },
            {
              'Type': 'VideoAudio',
              'Conditions': [
                {
                  'Condition': 'LessThanEqual',
                  'Property': 'AudioChannels',
                  'Value': '8',
                },
              ],
            },
          ],
          'TranscodingProfiles': [
            {'Type': 'Video', 'Container': 'ts', 'Protocol': 'hls',
             'VideoCodec': 'h264', 'AudioCodec': 'aac', 'MaxAudioChannels': '8',
             'Context': 'Streaming'},
            {'Type': 'Audio', 'Container': 'mp3', 'AudioCodec': 'mp3',
             'MaxAudioChannels': '8', 'Context': 'Streaming'},
          ],
          'SubtitleProfiles': [
            {'Format': 'srt', 'Method': 'External'},
            {'Format': 'subrip', 'Method': 'External'},
            {'Format': 'vtt', 'Method': 'External'},
            {'Format': 'webvtt', 'Method': 'External'},
            {'Format': 'ttml', 'Method': 'External'},
            {'Format': 'ass', 'Method': 'Embed'},
            {'Format': 'ssa', 'Method': 'Embed'},
            {'Format': 'sub', 'Method': 'Embed'},
            // libmpv can decode PGS/PGSSUB in the original MKV/MP4 stream.
            // Keep an Encode path available for servers that must burn subtitles.
            {'Format': 'pgs', 'Method': 'Embed'},
            {'Format': 'pgssub', 'Method': 'Embed'},
            {'Format': 'pgs', 'Method': 'Encode'},
            {'Format': 'pgssub', 'Method': 'Encode'},
            {'Format': 'dvdsub', 'Method': 'Encode'},
            {'Format': 'idx', 'Method': 'Encode'},
            {'Format': 'dvbsub', 'Method': 'Encode'},
          ],
        },
      },
    );
    final errorCode = result['ErrorCode']?.toString();
    if (onSourceMetadata != null &&
        (errorCode == null || errorCode.isEmpty || errorCode == 'NoCompatibleStream')) {
      final raw = (result['MediaSources'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>();
      // Metadata only: never expose an unapproved, constructed or transcode URL.
      onSourceMetadata([
        for (final entry in raw)
          if (entry['Id'] is String && (entry['Id'] as String).isNotEmpty &&
              (mediaSourceId == null || entry['Id'] == mediaSourceId))
            PlaybackPlan(
              item: item,
              mediaSourceId: entry['Id'] as String,
              container: entry['Container']?.toString(),
              tracks: (entry['MediaStreams'] as List<dynamic>? ?? [])
                  .whereType<Map<String, dynamic>>()
                  .map(MediaTrackInfo.fromJson)
                  .toList(growable: false),
            ),
      ]);
    }
    bool didExactRetry = false;
    String? retryErrorCode;
    Future<List<PlaybackPlan>?> retryExactOriginal(List<dynamic> sources) async {
      if (!retryOriginalNegotiation ||
          didExactRetry ||
          !directPlayOnly ||
          forceVideoTranscode ||
          serverPathOnly ||
          item.isAudio) {
        return null;
      }
      final eligible = sources.whereType<Map<String, dynamic>>().where(
          (source) => mediaSourceId == null || source['Id'] == mediaSourceId).toList();
      if (eligible.length != 1) return null;
      final exact = eligible.single;
      if (exact['RequiresOpening'] == true) return null;
      final id = exact['Id']?.toString();
      if (id == null || id.isEmpty) return null;
      final tracks = (exact['MediaStreams'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>().toList();
      final scoped = await scopedOriginalProfile?.call(
          tracks.map(MediaTrackInfo.fromJson).toList());
      final hasEmbeddedSubtitle = tracks.any((track) => track['Type'] == 'Subtitle');
      final hasDefaultSubtitle = ((_asInt(exact['DefaultSubtitleStreamIndex']) ?? -1) >= 0) ||
          tracks.any((track) => track['Type'] == 'Subtitle' &&
              (track['IsDefault'] == true || track['IsForced'] == true));
      // The scoped retry replaces the old default-subtitle retry, so retain
      // its no-burn behavior without overriding an explicit track selection.
      final localSubtitles = subtitleStreamIndex == null && hasEmbeddedSubtitle &&
          (preferLocalSubtitles || (scoped != null && hasDefaultSubtitle));
      if (!localSubtitles && scoped == null) return null;
      didExactRetry = true;
      try {
        final retry = await negotiateSources(item,
          directPlayOnly: true, startAt: startAt, maxStreamingBitrate: maxStreamingBitrate,
          allowAudioStreamCopy: allowAudioStreamCopy, deviceProfile: scoped ?? deviceProfile,
          mediaSourceId: id, audioStreamIndex: audioStreamIndex,
          subtitleStreamIndex: localSubtitles ? -1 : subtitleStreamIndex,
          preferLocalSubtitles: localSubtitles);
        return retry.any((plan) => plan.supportsDirectPlay && plan.mediaSourceId == id)
            ? retry : null;
      } on JellyfinNoPlaybackPath catch (error) {
        retryErrorCode = error.errorCode;
        return null;
      }
    }

    if (errorCode != null && errorCode.isNotEmpty) {
      if (directPlayOnly && errorCode == 'NoCompatibleStream') {
        final retry = await retryExactOriginal(
          result['MediaSources'] as List<dynamic>? ?? const []);
        if (retry != null) return retry;
        throw JellyfinNoPlaybackPath(noDirectSource, errorCode: errorCode);
      }
      final message = switch (errorCode) {
        'NoCompatibleStream' when noSmoothSource != null => noSmoothSource,
        'NoCompatibleStream' =>
          'Jellyfin 返回 NoCompatibleStream：服务器没有为该项目返回可读取的媒体源。这不是播放器解码失败；请检查该项目的文件版本/路径是否在线，以及当前账号是否有播放权限。',
        'NotAllowed' => '当前 Jellyfin 账号没有播放此媒体的权限（NotAllowed）',
        'RateLimitExceeded' => 'Jellyfin 已达到播放或转码并发限制（RateLimitExceeded）',
        _ => 'Jellyfin 播放请求失败：$errorCode',
      };
      throw JellyfinPlaybackInfoException(message, errorCode: errorCode);
    }
    final sources = (result['MediaSources'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>().toList();
    if (sources.isEmpty) {
      if (directPlayOnly) throw const JellyfinNoPlaybackPath(noDirectSource);
      if (noSmoothSource != null) throw JellyfinApiException(noSmoothSource);
      throw JellyfinApiException(
        'Jellyfin 的 PlaybackInfo 返回了空媒体源列表（itemId=${item.id}）。请检查服务端媒体源是否可读取；资源详情里的轨道元数据不代表当前文件路径仍可访问。');
    }
    final directDeclines = <String>{};
    for (final source in sources) {
      if (source['SupportsDirectPlay'] == true ||
          (mediaSourceId != null && source['Id'] != mediaSourceId)) {
        continue;
      }
      final metadata = source['TranscodeReasons'];
      directDeclines.addAll(ServerVideoDelivery.describeReasons(
          metadata is List ? metadata.whereType<String>() :
              (metadata is String ? [metadata] : const <String>[]),
          knownOnly: true));
      final path = source['TranscodingUrl'];
      // Under strict-original only inspect allowlisted labels, never use the
      // URL or expose its server, token, identifiers, or arbitrary values.
      final uri = path is String ? Uri.tryParse(path) : null;
      if (uri != null) {
        try {
          directDeclines.addAll(ServerVideoDelivery(uri).knownReasons);
        } on FormatException {
          // A malformed diagnostic field must not change playback.
        }
      }
    }
    final directDetail = directDeclines.isEmpty
        ? ''
        : ' Jellyfin 原因：${directDeclines.take(3).join('、')}。';
    final results = <PlaybackPlan>[];
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      final sourceId = source['Id']?.toString() ?? item.id;
      if (mediaSourceId != null && sourceId != mediaSourceId) continue;
      final transcode = source['TranscodingUrl']?.toString();
      final sourceBitrate = (source['Bitrate'] as num?)?.toInt();
      // Static streams bypass the server's encoder limit. Known over-budget
      // versions can only be offered via the negotiated server stream.
      final fitsStatic = cap == null ||
          (sourceBitrate != null && sourceBitrate > 0 && sourceBitrate <= cap);
      final supportsDirectPlay = !forceVideoTranscode && !serverPathOnly && fitsStatic &&
          source['SupportsDirectPlay'] == true;
      if (directPlayOnly && !supportsDirectPlay) continue;
      final supportsDirectStream = !forceVideoTranscode && !serverPathOnly && !directPlayOnly && fitsStatic &&
          source['SupportsDirectStream'] == true;
      final supportsDirect = supportsDirectPlay || supportsDirectStream;
      final direct = item.isAudio
          ? endpoint('Audio/${item.id}/stream', {'static': 'true', 'mediaSourceId': sourceId})
          : endpoint('Videos/${item.id}/stream', {'static': 'true', 'mediaSourceId': sourceId});
      final transcodeUri = !directPlayOnly && transcode != null && transcode.isNotEmpty
          ? resolveMediaUrl(transcode) : null;
      if (!supportsDirect && transcodeUri == null) continue;
      final subtitles = <ExternalSubtitle>[];
      final tracks = (source['MediaStreams'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>().toList();
      final trackInfo = tracks.where((track) =>
        track['Type'] == 'Audio' || track['Type'] == 'Subtitle' || track['Type'] == 'Video')
        .map(MediaTrackInfo.fromJson).toList();
      for (final track in tracks) {
        if (track['Type'] != 'Subtitle' ||
            (track['IsExternal'] != true && track['DeliveryMethod'] != 'External')) {
          continue;
        }
        final raw = track['DeliveryUrl']?.toString();
        if (raw == null || raw.isEmpty) continue;
        try {
          final uri = resolveMediaUrl(raw);
          subtitles.add(ExternalSubtitle(
            label: (track['DisplayTitle'] ?? track['Title'] ??
                track['Language'] ?? '外置字幕').toString(),
            uri: uri, index: _asInt(track['Index']),
          ));
        } on FormatException {
          // Jellyfin can provide server-local filesystem paths for .strm.
          // These cannot be downloaded by the Windows client.
        } on JellyfinApiException {
          // Never send auth credentials to an untrusted subtitle origin.
        }
      }
      results.add(PlaybackPlan(item: item, mediaSourceId: sourceId,
        name: (source['Name'] ?? '媒体源 ${i + 1}').toString(),
        container: source['Container']?.toString(),
        sizeBytes: _asInt(source['Size']),
        runTimeTicks: _asInt(source['RunTimeTicks']),
        defaultAudioStreamIndex: _asInt(source['DefaultAudioStreamIndex']),
        serverAudioStreamIndex: audioStreamIndex,
        serverSubtitleStreamIndex:
            preferLocalSubtitles && directPlayOnly && subtitleStreamIndex == -1
                ? null : subtitleStreamIndex,
        bitrate: sourceBitrate,
        playSessionId: result['PlaySessionId']?.toString(),
        supportsDirectPlay: supportsDirectPlay,
        supportsDirectStream: supportsDirectStream,
        directUrl: supportsDirect ? direct : null,
        transcodeUrl: transcodeUri,
        transcodeProtocol: source['TranscodingSubProtocol']?.toString(),
        videoTranscodeRequested: forceVideoTranscode,
        externalSubtitles: subtitles, tracks: trackInfo));
    }
    if (results.every((plan) => !plan.supportsDirectPlay)) {
      final retry = await retryExactOriginal(sources);
      if (retry != null) return retry;
    }

    // A PGS burn-in offer is not evidence that the original cannot play.
    // In an original-preferring Android profile, ask once for this exact
    // edition without server-side subtitles. Static still carries all
    // embedded tracks, including PGS, for local selection/composition.
    if (retryOriginalNegotiation && !didExactRetry &&
        (preferDirectWithEmbeddedPgs || scopedOriginalProfile != null) &&
        !forceVideoTranscode && !serverPathOnly &&
        !item.isAudio && audioStreamIndex == null && subtitleStreamIndex == null &&
        sources.length == 1 &&
        results.every((plan) => !plan.supportsDirectPlay)) {
      final only = sources.single;
      final id = only['Id']?.toString();
      final defaultIndex = _asInt(only['DefaultSubtitleStreamIndex']);
      final tracks = (only['MediaStreams'] as List<dynamic>? ?? const [])
          .whereType<Map>();
      final hasEmbeddedPgs = tracks.any((track) =>
          track['Type'] == 'Subtitle' && track['IsExternal'] != true &&
          const {'pgs', 'pgssub', 'hdmv_pgs_subtitle'}
              .contains(track['Codec']?.toString().trim().toLowerCase()) &&
          (track['IsDefault'] == true || track['IsForced'] == true ||
              (defaultIndex != null && defaultIndex >= 0 &&
                  _asInt(track['Index']) == defaultIndex)));
      if (id != null && id.isNotEmpty && only['RequiresOpening'] != true &&
          (mediaSourceId == null || mediaSourceId == id)) {
        final scoped = await scopedOriginalProfile?.call(
            tracks.whereType<Map<String, dynamic>>()
                .map(MediaTrackInfo.fromJson).toList());
        if (scoped != null ||
            (preferDirectWithEmbeddedPgs && hasEmbeddedPgs && results.isNotEmpty)) {
          try {
            final retry = await negotiateSources(item,
                directPlayOnly: true, allowAudioStreamCopy: allowAudioStreamCopy,
                startAt: startAt, maxStreamingBitrate: maxStreamingBitrate,
                deviceProfile: scoped ?? deviceProfile, mediaSourceId: id,
                subtitleStreamIndex: hasEmbeddedPgs ? -1 : null);
            if (retry.any((plan) => plan.supportsDirectPlay)) {
              // Keep the original session/URL available if the device rejects
              // the original's precise codec, audio, or display capabilities.
              return [...retry, ...results];
            }
          } on JellyfinNoPlaybackPath catch (error) {
            if (results.isEmpty) {
              if (directDetail.isEmpty || error.message.contains('Jellyfin 原因：')) rethrow;
              throw JellyfinNoPlaybackPath('${error.message}$directDetail',
                  errorCode: error.errorCode);
            }
            // Keep the previously authorized stream; never construct an
            // original URL for a server-rejected edition.
          }
        }
      }
    }
    if (results.isEmpty) {
      // A default image subtitle can make the server insist on burning it
      // even though the client can play the original. Ask once for the
      // same version without server-side subtitles. Never override a
      // requested track or invent a URL Jellyfin did not authorize.
      if (retryOriginalNegotiation && !didExactRetry &&
          !preferLocalSubtitles && !item.isAudio &&
          subtitleStreamIndex == null && audioStreamIndex == null && sources.length == 1) {
        final only = sources.single;
        final id = only['Id']?.toString();
        final streams = only['MediaStreams'] as List<dynamic>? ?? const [];
        final hasDefaultSubtitle = ((_asInt(only['DefaultSubtitleStreamIndex']) ?? -1) >= 0) ||
            streams.whereType<Map>().any((track) => track['Type'] == 'Subtitle' &&
                (track['IsDefault'] == true || track['IsForced'] == true));
        if (id != null && id.isNotEmpty && (mediaSourceId == null || id == mediaSourceId) &&
            hasDefaultSubtitle) {
          try {
            return await negotiateSources(item, forceVideoTranscode: forceVideoTranscode,
                directPlayOnly: directPlayOnly, allowAudioStreamCopy: allowAudioStreamCopy,
                startAt: startAt, maxStreamingBitrate: maxStreamingBitrate,
                deviceProfile: deviceProfile, mediaSourceId: id, subtitleStreamIndex: -1,
                serverPathOnly: serverPathOnly);
          } on JellyfinNoPlaybackPath catch (error) {
            if (directDetail.isEmpty || error.message.contains('Jellyfin 原因：')) rethrow;
            throw JellyfinNoPlaybackPath('${error.message}$directDetail',
                errorCode: error.errorCode);
          }
        }
      }
      if (directPlayOnly) {
        throw JellyfinNoPlaybackPath('$noDirectSource$directDetail',
            errorCode: retryErrorCode);
      }
      if (noSmoothSource != null) throw JellyfinApiException(noSmoothSource);
      throw JellyfinNoPlaybackPath(
        'Jellyfin 找到了 ${sources.length} 个媒体源，但没有提供可播放的直放或转码链接。$directDetail');
    }
    return results;
  }

  Future<PlaybackPlan> negotiatePlayback(JellyfinItem item) async =>
      (await negotiateSources(item)).first;

  /// Download same-origin subtitles without exposing the access token in URLs.
  /// Redirects are disabled so credentials cannot be forwarded to other hosts.
  Future<String> downloadSubtitle(ExternalSubtitle subtitle) async {
    final uri = resolveMediaUrl(subtitle.uri.toString());
    final request = http.Request('GET', uri)..headers.addAll(headers);
    request.followRedirects = false;
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw const JellyfinApiException('字幕下载失败：网络连接异常');
    }
    if (response.statusCode != 200) {
      throw JellyfinApiException('字幕下载失败：HTTP ${response.statusCode}');
    }
    const maxBytes = 2 * 1024 * 1024;
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(const Duration(seconds: 20))) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const JellyfinApiException('字幕文件超过 2 MB 限制');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Optional evidence for the playback details panel. Only inspect the
  /// current account/device/item/source, not another person's session.
  Future<LiveVideoDelivery?> activeVideoDelivery(PlaybackPlan plan) async {
    final account = userId;
    final currentToken = token;
    final origin = _base;
    if (account == null || currentToken == null || origin == null) return null;
    try {
      final request = http.Request('GET', endpoint('Sessions', {
        'DeviceId': deviceId,
        'ActiveWithinSeconds': '45',
      }))..followRedirects = false;
      request.headers.addAll(headers);
      final data = await (() async {
        final response = await _client.send(request);
        if (response.statusCode != 200) {
          await response.stream.drain<void>();
          return null;
        }
        final body = await response.stream.bytesToString();
        return jsonDecode(body);
      })().timeout(const Duration(seconds: 3));
      if (account != userId || currentToken != token || origin != _base ||
          data is! List) {
        return null;
      }
      LiveVideoDelivery? match;
      for (final session in data.whereType<Map<String, dynamic>>()) {
        if (session['DeviceId'] != deviceId || session['UserId'] != account) continue;
        final nowPlaying = session['NowPlayingItem'];
        final play = session['PlayState'];
        final info = session['TranscodingInfo'];
        if (nowPlaying is! Map || nowPlaying['Id'] != plan.item.id ||
            play is! Map || play['MediaSourceId'] != plan.mediaSourceId ||
            play['PlayMethod'] == 'DirectPlay' ||
            info is! Map<String, dynamic>) {
          continue;
        }
        final reportedSession = play['PlaySessionId'];
        if (reportedSession != null && plan.playSessionId != null &&
            reportedSession != plan.playSessionId) {
          continue;
        }
        if (match != null) return null;
        match = LiveVideoDelivery.fromTranscodingInfo(info);
      }
      return match;
    } catch (_) {
      // Servers can hide session details. Negotiated/unknown labels remain.
      return null;
    }
  }

  static int durationTicks(Duration duration) => duration.inMicroseconds * 10;

  Future<void> reportPlayback(String event, PlaybackPlan plan,
      {required Duration position, bool paused = false,
       String? playMethod, bool failed = false}) async {
    if (!{'start', 'progress', 'stopped'}.contains(event)) throw ArgumentError.value(event);
    final path = switch (event) {
      'start' => 'Sessions/Playing',
      'progress' => 'Sessions/Playing/Progress',
      _ => 'Sessions/Playing/Stopped',
    };
    await _request(path, payload: {
      'ItemId': plan.item.id,
      'MediaSourceId': plan.mediaSourceId,
      if (plan.playSessionId != null) 'PlaySessionId': plan.playSessionId,
      'PositionTicks': durationTicks(position),
      if (event != 'stopped') ...{
        'CanSeek': true,
        'IsPaused': paused,
        'IsMuted': false,
        'PlayMethod': playMethod ?? 'DirectPlay',
        if (playMethod == 'Transcode' && plan.serverAudioStreamIndex != null)
          'AudioStreamIndex': plan.serverAudioStreamIndex,
        if (playMethod == 'Transcode' && plan.serverSubtitleStreamIndex != null)
          'SubtitleStreamIndex': plan.serverSubtitleStreamIndex,
      },
      if (event == 'stopped') 'Failed': failed,
    });
  }

  /// Revoke this login on Jellyfin, without forwarding the token on redirects.
  /// Require a successful HTTP response; a proxy 401/403 does not prove revocation.
  Future<void> logoutRemote() async {
    if (token == null) return;
    final request = http.Request('POST', endpoint('Sessions/Logout'))
      ..followRedirects = false
      ..headers.addAll(headers);
    final response = await _client.send(request).then(http.Response.fromStream)
        .timeout(const Duration(seconds: 5));
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      throw JellyfinApiException('服务器退出登录未确认（HTTP $status）',
          statusCode: status);
    }
  }

  void logout() {
    _sessionEpoch++;
    token = null;
    userId = null;
    username = null;
    serverName = null;
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

class ExternalSubtitle {
  final String label;
  final Uri uri;
  final int? index;
  const ExternalSubtitle({required this.label, required this.uri, this.index});
}

/// Server metadata is only used when it can be matched to an actual player track.
int? _asInt(Object? value) => value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');

class MediaTrackInfo {
  final String type;
  final String? title, language, codec, displayTitle, profile, codecTag;
  final int? dolbyVisionProfile, dvBlSignalCompatibilityId, dvLevel;
  final int? dvVersionMajor, dvVersionMinor, rpuPresentFlag, elPresentFlag, blPresentFlag, bitDepth;
  final bool? hdr10PlusPresentFlag;
  final String? channels, channelLayout, colorSpace, colorTransfer;
  final String? colorPrimaries, videoRange, videoRangeType, deliveryMethod;
  final int? index, channelCount, sampleRate, bitRate, width, height;
  final double? frameRate;
  final bool? isDefault, isForced, isExternal;
  const MediaTrackInfo({
    required this.type, this.title, this.language, this.codec, this.displayTitle,
    this.profile, this.codecTag, this.dolbyVisionProfile, this.dvBlSignalCompatibilityId,
    this.dvLevel, this.dvVersionMajor, this.dvVersionMinor,
    this.rpuPresentFlag, this.elPresentFlag, this.blPresentFlag, this.hdr10PlusPresentFlag,
    this.bitDepth, this.channels, this.channelLayout, this.colorSpace,
    this.colorTransfer, this.colorPrimaries, this.videoRange, this.videoRangeType,
    this.deliveryMethod, this.index, this.channelCount, this.sampleRate,
    this.bitRate, this.width, this.height, this.frameRate, this.isDefault,
    this.isForced, this.isExternal,
  });
  factory MediaTrackInfo.fromJson(Map<String, dynamic> json) => MediaTrackInfo(
    type: json['Type']?.toString() ?? '',
    title: json['Title']?.toString(), language: json['Language']?.toString(),
    codec: json['Codec']?.toString(), displayTitle: json['DisplayTitle']?.toString(),
    profile: json['Profile']?.toString(), codecTag: json['CodecTag']?.toString(),
    dolbyVisionProfile: _asInt(json['DvProfile']),
    dvBlSignalCompatibilityId: _asInt(json['DvBlSignalCompatibilityId']),
    dvLevel: _asInt(json['DvLevel']),
    dvVersionMajor: _asInt(json['DvVersionMajor']),
    dvVersionMinor: _asInt(json['DvVersionMinor']),
    rpuPresentFlag: _asInt(json['RpuPresentFlag']),
    elPresentFlag: _asInt(json['ElPresentFlag']),
    blPresentFlag: _asInt(json['BlPresentFlag']),
    hdr10PlusPresentFlag: json['Hdr10PlusPresentFlag'] as bool?,
    bitDepth: _asInt(json['BitDepth']), channels: json['ChannelLayout']?.toString(),
    channelLayout: json['ChannelLayout']?.toString(),
    colorSpace: json['ColorSpace']?.toString(),
    colorTransfer: json['ColorTransfer']?.toString(),
    colorPrimaries: json['ColorPrimaries']?.toString(),
    videoRange: json['VideoRange']?.toString(),
    videoRangeType: json['VideoRangeType']?.toString(),
    deliveryMethod: json['DeliveryMethod']?.toString(),
    index: (json['Index'] as num?)?.toInt(),
    channelCount: (json['Channels'] as num?)?.toInt(),
    sampleRate: (json['SampleRate'] as num?)?.toInt(),
    bitRate: (json['BitRate'] as num?)?.toInt(),
    width: (json['Width'] as num?)?.toInt(),
    height: (json['Height'] as num?)?.toInt(),
    frameRate: _positiveFrameRate(json['AverageFrameRate']) ??
        _positiveFrameRate(json['RealFrameRate']),
    isDefault: json['IsDefault'] as bool?,
    isForced: json['IsForced'] as bool?,
    isExternal: json['IsExternal'] as bool?,
  );
  static double? _positiveFrameRate(Object? value) {
    final rate = value is num ? value.toDouble() : null;
    return rate != null && rate.isFinite && rate > 0 ? rate : null;
  }

  bool get isDolbyVision {
    final range = (videoRangeType ?? videoRange ?? '').toLowerCase();
    final tag = (codecTag ?? '').toLowerCase();
    return (dolbyVisionProfile ?? 0) > 0 || range.contains('dolby') ||
      range.contains('dovi') || ['dvhe', 'dvh1'].contains(tag) ||
      (profile ?? '').toLowerCase().contains('dolby vision');
  }

  bool get isDolbyVisionProfile81 {
    final range = (videoRangeType ?? videoRange ?? '').toLowerCase();
    final profile = dolbyVisionProfile;
    final compatibility = dvBlSignalCompatibilityId;
    // A generic HDR10-compatible range can also describe a P7 base layer.
    // Prefer the server's explicit Dolby Vision configuration over the label.
    if (profile != null && profile > 0 && profile != 8) return false;
    if (compatibility != null && compatibility != 1) return false;
    if (profile == 8 && compatibility == 1) return true;
    return range.contains('doviwithhdr10');
  }

  bool get isHdr {
    final transfer = (colorTransfer ?? '').toLowerCase();
    final range = (videoRangeType ?? videoRange ?? '').toLowerCase();
    final p = (profile ?? '').toLowerCase();
    return isDolbyVision || transfer.contains('smpte2084') || transfer.contains('pq') ||
        transfer.contains('arib-std-b67') || transfer.contains('hlg') ||
        range.contains('hdr') || range.contains('hlg') || range.contains('dolby') || range.contains('dovi') ||
        p.contains('dolby vision') || p.contains('hdr10');
  }
  String get hdrLabel {
    final range = (videoRangeType ?? videoRange ?? '').toLowerCase();
    final transfer = (colorTransfer ?? '').toLowerCase();
    if (isDolbyVisionProfile81) return 'Dolby Vision P8.1';
    if (dolbyVisionProfile == 8 && dvBlSignalCompatibilityId == 4) return 'Dolby Vision P8.4';
    if (dolbyVisionProfile == 8 && dvBlSignalCompatibilityId == 2) return 'Dolby Vision P8.2';
    // For P7, show the codec level separately from the profile and BL ID.
    final level = dvLevel;
    if (dolbyVisionProfile == 7 && level != null && level > 0) {
      return 'Dolby Vision P7 · Level $level';
    }
    if (isDolbyVision) return dolbyVisionProfile == null ? 'Dolby Vision' : 'Dolby Vision P$dolbyVisionProfile';
    if (transfer.contains('arib') || transfer.contains('hlg') || range.contains('hlg')) return 'HLG';
    if ((profile ?? '').toLowerCase().contains('hdr10+') || range.contains('hdr10plus') || range.contains('hdr10+')) return 'HDR10+';
    if (range.contains('hdr10')) return 'HDR10';
    return 'HDR';
  }
}

class PlaybackPlan {
  final JellyfinItem item;
  final String mediaSourceId, name;
  final String? container;
  final int? bitrate, sizeBytes, runTimeTicks, defaultAudioStreamIndex;
  final int? serverAudioStreamIndex, serverSubtitleStreamIndex;
  final String? playSessionId;
  final Uri? directUrl, transcodeUrl;
  final String? transcodeProtocol;
  final bool videoTranscodeRequested;
  final List<ExternalSubtitle> externalSubtitles;
  final List<MediaTrackInfo> tracks;
  final bool supportsDirectPlay, supportsDirectStream;
  const PlaybackPlan({required this.item, required this.mediaSourceId,
    this.name = '默认媒体源', this.container, this.bitrate, this.sizeBytes,
    this.runTimeTicks, this.defaultAudioStreamIndex,
    this.serverAudioStreamIndex, this.serverSubtitleStreamIndex,
    this.playSessionId, this.directUrl, this.transcodeUrl, this.transcodeProtocol,
    this.videoTranscodeRequested = false,
    this.externalSubtitles = const [], this.tracks = const [],
    this.supportsDirectPlay = false, this.supportsDirectStream = false});

  // Prefer indices advertised by the actual server URL; the source's
  // default metadata is only the fallback when the stream omits the index.
  int? get activeServerAudioIndex =>
      _serverQueryIndex('AudioStreamIndex') ?? serverAudioStreamIndex ?? defaultAudioStreamIndex;
  int? get activeServerSubtitleIndex =>
      _serverQueryIndex('SubtitleStreamIndex') ?? serverSubtitleStreamIndex;

  int? _serverQueryIndex(String name) {
    final parameters = transcodeUrl?.queryParameters;
    if (parameters == null) return null;
    final key = name.toLowerCase();
    for (final entry in parameters.entries) {
      if (entry.key.toLowerCase() == key) return int.tryParse(entry.value);
    }
    return null;
  }

  /// Refuse a new session if its URL points to a different requested track.
  bool honorsServerTracks({int? audio, int? subtitle}) {
    if (transcodeUrl == null) return false;
    if (audio != null && _serverQueryIndex('AudioStreamIndex') != audio) return false;
    if (subtitle == null) return true;
    final output = _serverQueryIndex('SubtitleStreamIndex');
    if (subtitle == -1) return output == null || output == -1;
    return output == subtitle ||
        (output == null && externalSubtitles.any((track) => track.index == subtitle));
  }

  MediaTrackInfo? matchTrack(String type, {String? title, String? language,
      String? codec, int? channelCount}) {
    final sameType = tracks.where((t) => t.type == type);
    if (title != null && title.trim().isNotEmpty) {
      final matches = sameType.where((t) => t.title == title || t.displayTitle == title).toList();
      if (matches.length == 1) return matches.single;
    }
    final lang = localizedLanguage(language);
    if (lang == null) return null;
    final matches = sameType.where((t) =>
      localizedLanguage(t.language) == lang &&
      (codec == null || t.codec == null || t.codec!.toLowerCase() == codec.toLowerCase()) &&
      (channelCount == null || t.channelCount == null || t.channelCount == channelCount)).toList();
    return matches.length == 1 ? matches.single : null;
  }
  Uri get preferredUrl => directUrl ?? transcodeUrl!;
  bool get transcodeFirst => directUrl == null;
  bool get canFallback => directUrl != null && transcodeUrl != null;
  String get playMethod => supportsDirectPlay || (directUrl != null && !supportsDirectStream)
      ? 'DirectPlay' : supportsDirectStream ? 'DirectStream' : 'Transcode';
  VideoDelivery videoDelivery({required bool serverPath}) {
    if (!serverPath && directUrl != null) {
      return playMethod == 'DirectStream'
          ? VideoDelivery.directStream : VideoDelivery.directPlay;
    }
    final url = transcodeUrl;
    if (url == null) return VideoDelivery.unknownTranscode;
    return ServerVideoDelivery(url).classify(
      requestedVideoEncode: videoTranscodeRequested,
    );
  }

  List<String> get knownServerDeliveryReasons {
    final url = transcodeUrl;
    return url == null ? const [] : ServerVideoDelivery(url).knownReasons;
  }

  List<String> get serverDeliveryReasons {
    final url = transcodeUrl;
    return url == null ? const [] : ServerVideoDelivery(url).reasons;
  }

  MediaTrackInfo? get videoTrack {
    for (final track in tracks) {
      if (track.type == 'Video') return track;
    }
    return null;
  }
  bool get isHdr => videoTrack?.isHdr ?? false;
  bool get isDolbyVision => videoTrack?.isDolbyVision ?? false;
  bool get isDolbyVisionProfile81 => videoTrack?.isDolbyVisionProfile81 ?? false;
  bool get isDolbyVisionProfile7 => videoTrack?.dolbyVisionProfile == 7;

  // P7 also needs verified decoder output and a local retry before asking
  // the server to re-encode. Do not conflate it with the P8.1 format label.
  bool get needsDolbyVisionDecodeRecovery =>
      isDolbyVisionProfile7 || isDolbyVisionProfile81;
  String get displayName =>
      "$name${container == null ? '' : ' · $container'}${bitrate == null ? '' : ' · ${(bitrate! / 1000000).toStringAsFixed(1)} Mbps'}";
}

class QuickConnectChallenge {
  const QuickConnectChallenge._(this._server, this.code, this._secret);
  final Uri _server;
  final String code;
  final String _secret;
}

class QuickConnectCredentials {
  const QuickConnectCredentials._(this._server, this._token, this._id, this._name);
  final Uri _server;
  final String _token, _id, _name;
}

enum VideoLibraryKind {
  movie('Movie'), series('Series'), episode('Episode'),
  mixed('Movie,Series,MusicAlbum,Audio'),
  movieAndVideo('Movie,Video'),
  mixedVideos('Movie,Series,Video');
  const VideoLibraryKind(this.apiName);
  final String apiName;
  List<String> get types => apiName.split(',');
}

enum VideoLibraryOrder {
  title('SortName', 'Ascending'),
  added('DateCreated,SortName', 'Descending,Ascending'),
  year('ProductionYear,SortName', 'Descending,Ascending');
  const VideoLibraryOrder(this.sortBy, this.sortOrder);
  final String sortBy, sortOrder;
}

/// A page of search results; total can be unknown on older server versions.
class SearchPage {
  final List<JellyfinItem> items;
  final int? total;
  final int? receivedCount;
  const SearchPage({required this.items, required this.total, this.receivedCount});
}

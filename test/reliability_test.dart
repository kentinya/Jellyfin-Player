import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('GET retries transient 503 then succeeds', () async {
    var attempts = 0;
    final api = JellyfinApi(deviceId: 'retry-test', client: MockClient((request) async {
      attempts++;
      if (attempts < 3) return http.Response('unavailable', 503);
      return http.Response(jsonEncode({'Items': <Object>[], 'TotalRecordCount': 0}), 200);
    }));
    api.setServer('https://example.com/jellyfin');
    api.restoreSession(serverUrl: 'https://example.com/jellyfin',
      savedToken: 'test-token', savedUserId: 'user1', savedUsername: 'user');
    final result = await api.searchItems('hello');
    expect(result.total, 0);
    expect(attempts, 3);
    api.dispose();
  });

  test('POST authentication is never retried', () async {
    var attempts = 0;
    final api = JellyfinApi(deviceId: 'retry-test', client: MockClient((request) async {
      attempts++;
      return http.Response('unavailable', 503);
    }));
    api.setServer('https://example.com');
    await expectLater(api.login('user', 'pass'), throwsA(isA<JellyfinApiException>()));
    expect(attempts, 1);
    api.dispose();
  });

  test('401 is a typed, non-retryable authentication failure', () async {
    var attempts = 0;
    final api = JellyfinApi(deviceId: 'retry-test', client: MockClient((request) async {
      attempts++;
      return http.Response('unauthorized', 401);
    }));
    api.restoreSession(serverUrl: 'https://example.com',
      savedToken: 'expired', savedUserId: 'u', savedUsername: 'user');
    try {
      await api.fetchItems();
      fail('Expected an authentication error');
    } on JellyfinApiException catch (error) {
      expect(error.kind, JellyfinFailureKind.unauthorized);
      expect(error.isAuthenticationFailure, isTrue);
      expect(error.isRetryable, isFalse);
    }
    expect(attempts, 1);
    api.dispose();
  });

  test('invalid JSON produces typed protocol failure', () async {
    final api = JellyfinApi(deviceId: 'test', client: MockClient((request) async =>
        http.Response('not-json', 200)));
    api.restoreSession(serverUrl: 'https://example.com',
      savedToken: 'token', savedUserId: 'u', savedUsername: 'user');
    await expectLater(api.fetchItems(), throwsA(isA<JellyfinApiException>()
      .having((e) => e.kind, 'kind', JellyfinFailureKind.invalidResponse)));
    api.dispose();
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_segments.dart';

void main() {
  const item = '0123456789abcdef0123456789abcdef';
  const outro = {
    'ItemId': item,
    'Type': 'Outro',
    'StartTicks': 20000000,
    'EndTicks': 30000000,
  };

  test(
      'optional authenticated endpoint respects proxy path and missing support',
      () async {
    var count = 0;
    final api = JellyfinApi(client: MockClient((req) async {
      expect(req.url.path, '/jellyfin/MediaSegments/$item');
      expect(req.headers['authorization'], contains('Token="test"'));
      return ++count == 1
          ? http.Response(
              jsonEncode({
                'Items': [outro]
              }),
              200)
          : http.Response('', 404);
    }))
      ..setServer('https://example.test/jellyfin')
      ..token = 'test';
    addTearDown(api.dispose);
    final segments = await api.fetchVideoSegments(item);
    expect(segments.single.label, '跳过片尾');
    expect(await api.fetchVideoSegments(item), isEmpty);
    expect(count, 2);
  });

  test('rejects unknown types, other items and malformed times', () {
    final parts = VideoSegment.parse([
      outro,
      {...outro, 'Type': 'Commercial'},
      {...outro, 'ItemId': 'other'},
      {...outro, 'StartTicks': 30000000},
      {...outro, 'EndTicks': '30000000'},
    ], item);
    expect(parts, hasLength(1));
    expect(
        VideoSegment.at(
                parts, const Duration(seconds: 2), const Duration(seconds: 5))
            ?.end,
        const Duration(seconds: 3));
    expect(
        VideoSegment.at(
            parts, const Duration(seconds: 3), const Duration(seconds: 5)),
        isNull);
    expect(
        VideoSegment.at(parts, const Duration(seconds: 2),
            const Duration(milliseconds: 2900)),
        isNull);
  });
}

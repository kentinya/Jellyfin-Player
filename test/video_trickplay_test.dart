import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_trickplay.dart';

void main() {
  test('uses the selected source and computes sheet and cell boundaries', () {
    const data = {
      'original': {
        '320': {
          'Width': 320,
          'Height': 180,
          'TileWidth': 4,
          'TileHeight': 2,
          'Interval': 10000,
          'ThumbnailCount': 10,
        }
      },
    };
    expect(TrickplayLayout.fromItem(data, 'other'), isNull);
    final layout = TrickplayLayout.fromItem(data, 'ORIGINAL')!;
    expect(layout.frame(const Duration(seconds: 70)),
        (sheet: 0, column: 3, row: 1));
    expect(layout.frame(const Duration(seconds: 80)),
        (sheet: 1, column: 0, row: 0));
    expect(layout.frame(const Duration(seconds: 100)), isNull);
  });

  test('requests the selected media source with auth, never a token URL',
      () async {
    const item = '0123456789abcdef0123456789abcdef';
    const source = '0123456789abcdef0123456789abcdea';
    var calls = 0;
    final api = JellyfinApi(client: MockClient((req) async {
      calls++;
      expect(req.headers['authorization'], contains('Token="private-token"'));
      expect(req.url.toString(), isNot(contains('private-token')));
      if (calls == 1) {
        expect(req.url.path, '/proxy/Users/example/Items/$item');
        return http.Response(
            jsonEncode({
              'Trickplay': {
                source: {
                  '320': {
                    'Width': 320,
                    'Height': 180,
                    'TileWidth': 4,
                    'TileHeight': 2,
                    'Interval': 10000,
                    'ThumbnailCount': 10,
                  }
                }
              }
            }),
            200);
      }
      expect(req.url.path, '/proxy/Videos/$item/TrickPlay/320/1.jpg');
      expect(req.url.queryParameters['MediaSourceId'], source);
      return http.Response.bytes([255, 216, 255, 0], 200);
    }))
      ..setServer('https://example.test/proxy')
      ..userId = 'example'
      ..token = 'private-token';
    addTearDown(api.dispose);
    final preview = (await api.fetchTrickplay(item, source))!;
    expect(await preview.sheet(1), [255, 216, 255, 0]);
    expect(await preview.sheet(1), [255, 216, 255, 0]);
    expect(calls, 2);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_decode_recovery.dart';

void main() {
  bool retry({
    bool windows = true,
    bool available = true,
    String? codec = 'hevc',
    bool idle = true,
    bool eof = false,
    String? width = '0',
    String? error,
    bool current = true,
  }) =>
      shouldRetryMissingHevcFrame(
        isWindows: windows,
        canRetrySoftware: available,
        codec: codec,
        idleActive: idle,
        eofReached: eof,
        videoWidth: width,
        openingError: error,
        isCurrentEntry: current,
      );

  final cases = [
    ('idle without EOF', retry(), true),
    ('EOF without idle', retry(idle: false, eof: true), true),
    ('idle and EOF', retry(eof: true), true),
    ('case insensitive HEVC', retry(codec: 'HEVC'), true),
    ('empty width', retry(width: ''), true),
    ('invalid width', retry(width: 'N/A'), true),
    ('absent width', retry(width: null), true),
    ('negative width', retry(width: '-1'), true),
    ('other platform', retry(windows: false), false),
    ('software retry unavailable', retry(available: false), false),
    ('other codec', retry(codec: 'h264'), false),
    ('unknown codec', retry(codec: null), false),
    ('neither idle nor EOF', retry(idle: false), false),
    ('decoded frame', retry(width: '1'), false),
    ('opening failed', retry(error: 'error'), false),
    ('obsolete entry', retry(current: false), false),
  ];
  for (final (name, actual, expected) in cases) {
    test('missing HEVC frame: $name', () => expect(actual, expected));
  }
}

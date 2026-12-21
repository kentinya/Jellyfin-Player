import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_buffer_profile.dart';

void main() {
  test('applies the requested Windows video cache in bytes up to 1 GiB', () {
    expect(VideoBufferProfile.property, 'options/demuxer-max-bytes');
    expect(
      VideoBufferProfile.request(sizeMiB: 192, windows: true, isAudio: false),
      '201326592',
    );
    expect(
      VideoBufferProfile.request(sizeMiB: 1024, windows: true, isAudio: false),
      '1073741824',
    );
    for (final size in [null, 0, -1, 1025]) {
      expect(
        VideoBufferProfile.request(sizeMiB: size, windows: true, isAudio: false),
        isNull,
      );
    }
    expect(
      VideoBufferProfile.request(sizeMiB: 512, windows: false, isAudio: false),
      isNull,
    );
    expect(
      VideoBufferProfile.request(sizeMiB: 512, windows: true, isAudio: true),
      isNull,
    );
  });
}

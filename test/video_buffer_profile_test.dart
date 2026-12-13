import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_buffer_profile.dart';

void main() {
  test('requests only the forward-cache cap on opt-in Windows video', () {
    expect(VideoBufferProfile.property, 'options/demuxer-max-bytes');
    expect(
      VideoBufferProfile.request(enabled: true, windows: true, isAudio: false),
      '201326592',
    );
    expect(
      VideoBufferProfile.request(enabled: false, windows: true, isAudio: false),
      isNull,
    );
    expect(
      VideoBufferProfile.request(enabled: true, windows: false, isAudio: false),
      isNull,
    );
    expect(
      VideoBufferProfile.request(enabled: true, windows: true, isAudio: true),
      isNull,
    );
  });
}

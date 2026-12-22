import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_software_video.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_recovery.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

const _inventory = r'''[
  {"codec":"av1","driver":"libdav1d"},
  {"codec":"hevc","driver":"hevc"},
  {"codec":"h264","driver":"h264"},
  {"codec":"vp9","driver":"vp9"},
  {"codec":"mpeg1video","driver":"mpeg1video"},
  {"codec":"mpeg2video","driver":"mpeg2video"},
  {"codec":"mpeg4","driver":"mpeg4"},
  {"codec":"flv1","driver":"flv"},
  {"codec":"msmpeg4v3","driver":"msmpeg4"},
  {"codec":"prores","driver":"prores"},
  {"codec":"vc1","driver":"vc1"},
  {"codec":"wmv2","driver":"wmv2"},
  {"codec":"theora","driver":"theora"},
  {"codec":"rv10","driver":"rv10"},
  {"codec":"rv20","driver":"rv20"},
  {"codec":"prores_raw","driver":"prores_raw"},
  {"codec":"vp8","driver":"vp8_mediacodec"},
  {"codec":"indeo5","driver":"indeo5"},
  {"codec":"vvc","driver":"vvc"}
]''';
MobileSoftwareVideo software({bool lowRam = false, int cores = 6}) =>
    MobileSoftwareVideo.fromInventory(
      _inventory,
      cores: cores,
      totalBytes: 4 * 1024 * 1024 * 1024,
      lowRam: lowRam,
    );

Map<String, dynamic> stream({
  String codec = 'hevc',
  String profile = 'Main 10',
  int width = 1920,
  int height = 1080,
  double fps = 24,
  int depth = 10,
  String range = 'SDR',
}) =>
    {
      'Type': 'Video',
      'Codec': codec,
      'Profile': profile,
      'VideoRangeType': range,
      'Width': width,
      'Height': height,
      'BitDepth': depth,
      'AverageFrameRate': fps,
    };

void main() {
  test('real mpv driver names exclude hardware wrappers and unknown codecs',
      () {
    final caps = software();
    expect(caps.codecs, {
      'av1',
      'hevc',
      'h264',
      'vp9',
      'mpeg1video',
      'mpeg2video',
      'mpeg4',
      'flv1',
      'msmpeg4v3',
      'prores',
      'vc1',
      'wmv2',
      'theora',
      'rv10',
      'rv20',
      'vvc',
    });
    expect(software(lowRam: true).codecs, caps.codecs);
    expect(software(cores: 2).codecs, caps.codecs);
  });

  test('software decoder inventory does not veto high resolution or fps', () {
    final caps = software(lowRam: true, cores: 2);
    expect(
        caps.allows(MediaTrackInfo.fromJson(
          stream(
              codec: 'av1',
              profile: 'main',
              width: 3840,
              height: 2160,
              fps: 60,
              range: 'Unknown'),
        )),
        isTrue);
    expect(caps.allows(MediaTrackInfo.fromJson(stream(range: 'HLG'))), isTrue);
    expect(caps.allows(MediaTrackInfo.fromJson(stream(codec: 'h266'))), isTrue);
    expect(
        caps.allows(MediaTrackInfo.fromJson(stream(codec: 'indeo5'))), isFalse);
  });

  test(
      'runtime software reopen is limited to one explicit video decoder failure',
      () {
    final recovery = MobilePlaybackRecovery();
    expect(recovery.observeRuntimeError('MediaCodec hardware decoder failed'),
        isFalse);
    recovery.decodedFrame();
    expect(recovery.observeRuntimeError('HTTP 403 MediaCodec cannot read'),
        isFalse);
    expect(
        recovery.observeRuntimeError(
            'hardware decoder falling back to software decoding'),
        isFalse);
    expect(recovery.observeRuntimeError('MediaCodec audio decoder failed'),
        isFalse);
    expect(recovery.observeRuntimeError('MediaCodec hardware decoder failed'),
        isTrue);
    expect(recovery.pending, isTrue);
    expect(recovery.takeRetry(), isTrue);
    expect(recovery.observeRuntimeError('MediaCodec decoder failed again'),
        isFalse);
  });
}

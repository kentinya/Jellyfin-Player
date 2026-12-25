import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_mpv_hdr_subtitles.dart';

Map<String, String> defaults() => {
      'options/sub-hdr-peak': 'auto',
      'options/sub-fonts-dir': '',
      'options/sub-font': 'sans-serif',
      'options/sub-color': '#FFFFFFFF',
      'options/sub-outline-color': '#FF000000',
      'options/sub-outline-size': '1.65',
      'options/sub-shadow-offset': '0',
      'options/sub-border-style': 'outline-and-shadow',
      'options/sub-visibility': 'no',
      'options/secondary-sub-visibility': 'no',
    };

void main() {
  test('libmpv owns both subtitles at 300 nits and restores session options',
      () async {
    final values = defaults();
    var fontReleased = false;
    final subtitles = MobileMpvHdrSubtitles(
      read: (key) async => values[key] ?? '',
      write: (key, value) async => values[key] = value,
      current: () => true,
      loadFont: () async => MobileMpvSubtitleFont(
          '/tmp/fonts', 'Noto Sans CJK SC', () async => fontReleased = true),
    );
    expect(await subtitles.enable(), isTrue);
    expect(subtitles.active, isTrue);
    expect(values['options/sub-hdr-peak'], '300');
    expect(values['options/sub-visibility'], 'yes');
    expect(values['options/secondary-sub-visibility'], 'yes');
    expect(values['options/sub-border-style'], 'outline-and-shadow');
    expect(await subtitles.close(), isTrue);
    expect(subtitles.active, isFalse);
    expect(fontReleased, isTrue);
    expect(values, defaults());
  });

  test('silent option rejection restores the original Flutter-only setup',
      () async {
    final values = defaults();
    final subtitles = MobileMpvHdrSubtitles(
      read: (key) async => values[key] ?? '',
      write: (key, value) async {
        // MediaKit does not throw when mpv refuses an option value.
        if (key != 'options/secondary-sub-visibility') values[key] = value;
      },
      current: () => true,
      loadFont: () async =>
          MobileMpvSubtitleFont('/tmp/fonts', 'Noto Sans CJK SC', () async {}),
    );
    expect(await subtitles.enable(), isFalse);
    expect(subtitles.active, isFalse);
    expect(values, defaults());
  });

  test('lack of a usable native font does not change mpv options', () async {
    final subtitles = MobileMpvHdrSubtitles(
      read: (_) async => throw StateError('must not read'),
      write: (_, __) async => throw StateError('must not write'),
      current: () => true,
      loadFont: () async => null,
    );
    expect(await subtitles.enable(), isFalse);
    expect(subtitles.active, isFalse);
  });
}

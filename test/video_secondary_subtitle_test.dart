import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/video_secondary_subtitle.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test('only offers a different real text track', () {
    expect(
        VideoSecondarySubtitle.supported(
            const SubtitleTrack('3', null, null, codec: 'subrip'), '1'),
        isTrue);
    expect(
        VideoSecondarySubtitle.supported(
            const SubtitleTrack('1', null, null, codec: 'ass'), '1'),
        isFalse);
    expect(
        VideoSecondarySubtitle.supported(
            const SubtitleTrack('3', null, null, codec: 'hdmv_pgs_subtitle'),
            '1'),
        isFalse);
  });

  test('uses the file-local setting and verifies that main is unchanged',
      () async {
    final writes = <(String, String)>[];
    Future<String> read(String key) async =>
        key == 'sid' ? '1' : writes.last.$2;
    Future<void> write(String key, String value) async =>
        writes.add((key, value));
    expect(
        await VideoSecondarySubtitle.apply('1',
            current: () => true, read: read, write: write),
        isFalse);
    expect(writes, isEmpty);
    expect(
        await VideoSecondarySubtitle.apply('2',
            current: () => true, read: read, write: write),
        isTrue);
    expect(writes.single, ('file-local-options/secondary-sid', '2'));
    expect(
        await VideoSecondarySubtitle.apply('no',
            current: () => true, read: read, write: write),
        isTrue);
  });

  test('does not write after a source change', () async {
    var current = true;
    expect(
        await VideoSecondarySubtitle.apply('2',
            current: () => current,
            read: (key) async {
              current = false;
              return '1';
            },
            write: (key, value) async => fail('stale write')),
        isFalse);
  });
}

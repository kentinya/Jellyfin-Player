import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_subtitle_selection.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  final subtitle = ExternalSubtitle(
      label: '简体中文', uri: Uri.parse('https://example.test/subtitle.srt'));
  test('late server subtitle cannot replace a newer choice', () async {
    final applied = <SubtitleTrack>[];
    final pending = Completer<String>();
    final selection = MobileSubtitleSelection(
      apply: (track) async => applied.add(track),
      isCurrent: () => true,
    );
    final first = selection.useServer(subtitle, (_) => pending.future);
    await selection.useEmbedded(SubtitleTrack.no());
    pending.complete('example subtitle');
    await first;
    expect(applied.map((track) => track.id), ['no']);
    expect(selection.external, isNull);
  });

  test('successful server text becomes an in-memory player subtitle', () async {
    SubtitleTrack? applied;
    final selection = MobileSubtitleSelection(
      apply: (track) async => applied = track,
      isCurrent: () => true,
    );
    await selection.useServer(subtitle, (value) async {
      expect(value, subtitle);
      return '1\n00:00:00,000 --> 00:00:01,000\n你好';
    });
    expect(applied?.data, isTrue);
    expect(applied?.title, '简体中文');
    expect(selection.external, subtitle);
  });
}

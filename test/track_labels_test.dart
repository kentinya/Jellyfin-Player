import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/track_labels.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

void main() {
  test('language aliases and real track filtering', () {
    expect(localizedLanguage('zho'), '中文');
    expect(localizedLanguage('zh-Hant'), '繁体中文');
    expect(localizedLanguage('yue'), '粤语');
    expect(localizedLanguage('eng'), '英语');
    expect(localizedLanguage('und'), isNull);
    expect(isRealTrack('auto'), isFalse);
    expect(isRealTrack('no'), isFalse);
    expect(isRealTrack('1'), isTrue);
    expect(trackName(title: '简体双语', language: 'chi', fallback: '未知'), '中文 · 简体双语');
    expect(trackName(language: 'jpn', fallback: '未知'), '日语');
    expect(trackDisplayTitle(title: 'AAC 5.1', language: 'zho', fallback: '音轨'), 'AAC 5.1');
    expect(trackDisplayTitle(title: 'Unknown', language: 'zho', fallback: '音轨'), '中文');
    expect(trackDisplayTitle(displayTitle: 'Chinese - AC3', fallback: '音轨'), 'Chinese - AC3');
  });
  test('server track matching never guesses ambiguous language', () {
    const item = JellyfinItem(id: '1', name: 'Movie', type: 'Movie');
    const plan = PlaybackPlan(item: item, mediaSourceId: 'a', tracks: [
      MediaTrackInfo(type: 'Subtitle', title: '简体', language: 'zho'),
      MediaTrackInfo(type: 'Subtitle', title: '繁体', language: 'chi'),
    ]);
    expect(plan.matchTrack('Subtitle', language: 'zh'), isNull);
    expect(plan.matchTrack('Subtitle', title: '繁体', language: 'zh')?.title, '繁体');
  });
  test('played items near completion start from beginning', () {
    const partial = JellyfinItem(id: '1', name: 'Movie', type: 'Movie',
      playbackPositionTicks: 50000000, runTimeTicks: 100000000);
    const finished = JellyfinItem(id: '1', name: 'Movie', type: 'Movie',
      playbackPositionTicks: 98000000, runTimeTicks: 100000000);
    expect(partial.resumeAt, const Duration(seconds: 5));
    expect(finished.resumeAt, Duration.zero);
  });
}

import 'package:flutter/foundation.dart';

import 'jellyfin_api.dart';

String _seriesKey(JellyfinItem item) => (item.seriesId?.isNotEmpty ?? false)
    ? 'series:${item.seriesId}'
    : 'item:${item.id}';

/// Preserve server ordering. A real resume wins over a Next Up suggestion
/// for the same show; avoid playing a later episode by accident.
List<JellyfinItem> buildSeriesWatchShelf(
    Iterable<JellyfinItem> resume, Iterable<JellyfinItem> next) {
  final seen = <String>{};
  return [
    for (final item in resume)
      if (item.type == 'Episode' &&
          item.hasResume &&
          !item.played &&
          seen.add(_seriesKey(item)))
        item,
    for (final item in next)
      if (item.type == 'Episode' && !item.played && seen.add(_seriesKey(item)))
        item,
  ];
}

/// Home shows unfinished items and recommendations on separate shelves.
({List<JellyfinItem> resume, List<JellyfinItem> next}) buildHomeWatchShelves(
    Iterable<JellyfinItem> resume, Iterable<JellyfinItem> next) {
  final resumed = resume
      .where((item) =>
          item.playable && !item.isAudio && !item.played && item.hasResume)
      .toList();
  final seen = <String>{};
  final watching = [
    for (final item in resumed)
      if (seen.add(_seriesKey(item))) item,
  ];
  return (
    resume: watching,
    next: [
      for (final item in next)
        if (item.type == 'Episode' &&
            !item.played &&
            seen.add(_seriesKey(item)))
          item,
    ],
  );
}

Future<List<JellyfinItem>> fetchRecentShelf(
    JellyfinApi api, JellyfinLibrary library) async {
  final page = await api.fetchVideoLibraryPage(
    kind: library.recentKind,
    parentId: library.id,
    order: VideoLibraryOrder.added,
    limit: library.isSeries ? 60 : 12,
    count: false,
  );
  return library.isSeries
      ? groupRecentEpisodes(page.items).take(12).toList()
      : page.items;
}

/// Group new episodes without using a series/season creation timestamp.
/// Groups follow the newest episode in the actual server-added result order.
List<JellyfinItem> groupRecentEpisodes(Iterable<JellyfinItem> episodes) {
  final seen = <String>{};
  return [
    for (final item in episodes)
      if (item.type == 'Episode' && seen.add(_seriesKey(item))) item,
  ];
}

String episodeShelfDetail(JellyfinItem episode, {String? prefix}) {
  const ticksPerMinute = 600000000;
  final runtime = episode.runTimeTicks;
  final remaining = episode.hasResume &&
          runtime != null &&
          runtime > episode.playbackPositionTicks
      ? ((runtime - episode.playbackPositionTicks) / ticksPerMinute).ceil()
      : null;
  final detail = [
    if (prefix != null) prefix,
    if (episode.parentIndexNumber != null) '第 ${episode.parentIndexNumber} 季',
    if (episode.indexNumber != null) '第 ${episode.indexNumber} 集',
    if (prefix == null && remaining != null) '剩 $remaining 分钟',
  ];
  return detail.isEmpty ? episode.name : detail.join(' · ');
}

/// Holds the home shelves for one signed-in library page. An already loaded
/// shelf is available immediately, while overlapping callers share one request.
class ScreenLibraryHomeCache {
  final _entries = <String, Future<List<JellyfinItem>>>{};

  Future<List<JellyfinItem>> recent(
      JellyfinLibrary library, Future<List<JellyfinItem>> Function() load) {
    final key = library.id;
    return _entries.putIfAbsent(key, () {
      late final Future<List<JellyfinItem>> request;
      request = Future<List<JellyfinItem>>.sync(load).then((items) {
        if (identical(_entries[key], request)) {
          _entries[key] = SynchronousFuture(items);
        }
        return items;
      });
      return request;
    });
  }

  void invalidate(String id) {
    _entries.remove(id);
  }

  void clear() {
    _entries.clear();
  }
}

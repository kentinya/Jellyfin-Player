class VideoChapter {
  const VideoChapter(this.title, this.start);
  final String title;
  final Duration start;

  /// Read the opened file's own timeline, not another Jellyfin media version.
  /// Only use this for unshifted, non-transcoded playback.
  static Future<List<VideoChapter>> read(
    Future<String> Function(String) property, {
    required Duration duration,
    required bool Function() isCurrent,
  }) async {
    if (duration <= Duration.zero || !isCurrent()) return const [];
    final clock = Stopwatch()..start();
    Future<String> get(String key) async {
      final left = const Duration(seconds: 2) - clock.elapsed;
      if (left <= Duration.zero || !isCurrent()) return '';
      try {
        return (await property(key).timeout(left)).trim();
      } catch (_) {
        return '';
      }
    }

    final count = int.tryParse(await get('chapter-list/count')) ?? 0;
    final chapters = <VideoChapter>[];
    for (var i = 0; i < count && i < 256; i++) {
      if (!isCurrent()) return const [];
      if (clock.elapsed >= const Duration(seconds: 2)) break;
      final seconds = double.tryParse(await get('chapter-list/$i/time'));
      if (seconds == null ||
          !seconds.isFinite ||
          seconds < 0 ||
          seconds >= duration.inMicroseconds / 1000000) {
        continue;
      }
      final start = Duration(microseconds: (seconds * 1000000).round());
      if (start >= duration ||
          chapters.any((chapter) => chapter.start == start)) {
        continue;
      }
      final title = await get('chapter-list/$i/title');
      chapters.add(VideoChapter(title.isEmpty ? '第 ${i + 1} 章' : title, start));
    }
    if (!isCurrent()) return const [];
    chapters.sort((a, b) => a.start.compareTo(b.start));
    return List.unmodifiable(chapters);
  }
}

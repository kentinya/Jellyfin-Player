enum VideoSegmentType { intro, outro }

class VideoSegment {
  const VideoSegment(this.type, this.start, this.end);
  final VideoSegmentType type;
  final Duration start, end;

  String get label => type == VideoSegmentType.intro ? '跳过片头' : '跳过片尾';

  static bool sameItem(String item, Object? other) {
    if (item.isEmpty || other is! String || other.isEmpty) return false;
    String key(String id) => id.replaceAll('-', '').toLowerCase();
    return key(item) == key(other);
  }

  static List<VideoSegment> parse(Object? items, String itemId) {
    if (items is! List) return const [];
    final result = <VideoSegment>[];
    for (final item in items) {
      if (item is! Map || !sameItem(itemId, item['ItemId'])) continue;
      final type = switch (item['Type']) {
        'Intro' => VideoSegmentType.intro,
        'Outro' => VideoSegmentType.outro,
        _ => null,
      };
      final start = item['StartTicks'];
      final end = item['EndTicks'];
      if (type == null ||
          start is! int ||
          end is! int ||
          start < 0 ||
          end <= start ||
          end > 8640000000000) {
        continue;
      }
      final first = Duration(microseconds: (start + 9) ~/ 10);
      final last = Duration(microseconds: (end + 9) ~/ 10);
      if (last > first) result.add(VideoSegment(type, first, last));
    }
    return List.unmodifiable(result);
  }

  static VideoSegment? at(
      Iterable<VideoSegment> segments, Duration position, Duration duration) {
    VideoSegment? choice;
    for (final segment in segments) {
      if (segment.start > position ||
          segment.end <= position ||
          segment.end > duration) {
        continue;
      }
      // Never let an overlapping label jump further past the current segment.
      if (choice == null || segment.end < choice.end) choice = segment;
    }
    return choice;
  }
}

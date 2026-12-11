class MusicLyricLine {
  const MusicLyricLine({required this.text, this.start, this.end});
  final String text;
  final Duration? start, end;

  static List<MusicLyricLine> parse(Map<String, dynamic> payload) {
    // Jellyfin 10.x: Lyrics. Newer servers: Tracks, each containing Lyrics.
    Object? read(Map row, String name) =>
        row[name] ?? row[name[0].toLowerCase() + name.substring(1)];
    Duration? time(Object? value) =>
        value is num && value.isFinite && value >= 0
            ? Duration(microseconds: value.toInt() ~/ 10)
            : null;
    List<MusicLyricLine> lines(Object? rows) => rows is! List
        ? const []
        : [
            for (final row in rows.whereType<Map>())
              if (read(row, 'Text') case final String text)
                if (text.trim().isNotEmpty || read(row, 'Start') is num)
                  MusicLyricLine(
                    text: text,
                    start: time(read(row, 'Start')),
                    end: time(read(row, 'End')),
                  ),
          ];

    final tracks = read(payload, 'Tracks');
    if (tracks is List) {
      for (final track in tracks.whereType<Map>()) {
        final result = lines(read(track, 'Lyrics'));
        if (result.isNotEmpty) return List.unmodifiable(result);
      }
    }
    return List.unmodifiable(lines(read(payload, 'Lyrics')));
  }

  static int activeIndex(List<MusicLyricLine> lines, Duration position) {
    var match = -1;
    for (var i = 0; i < lines.length; i++) {
      final start = lines[i].start;
      if (start == null || start > position) continue;
      if (match < 0 || start >= lines[match].start!) match = i;
    }
    if (match < 0 || lines[match].text.trim().isEmpty) return -1;
    final end = lines[match].end;
    return end != null && position >= end ? -1 : match;
  }
}

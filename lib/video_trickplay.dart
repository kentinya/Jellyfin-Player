import 'dart:async';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class TrickplayLayout {
  const TrickplayLayout(this.width, this.height, this.columns, this.rows,
      this.intervalMs, this.count);
  final int width, height, columns, rows, intervalMs, count;

  static TrickplayLayout? fromItem(Object? trickplay, String sourceId) {
    if (sourceId.isEmpty || trickplay is! Map) return null;
    String key(String id) => id.replaceAll('-', '').toLowerCase();
    final sources = trickplay.entries
        .where((e) => e.key is String && key(e.key as String) == key(sourceId))
        .toList();
    if (sources.length != 1 || sources.single.value is! Map) return null;
    final resolutions = sources.single.value as Map;
    final layouts = <TrickplayLayout>[];
    for (final entry in resolutions.entries) {
      final v = entry.value;
      if (v is! Map) continue;
      final w = v['Width'],
          h = v['Height'],
          cols = v['TileWidth'],
          rows = v['TileHeight'],
          ms = v['Interval'],
          count = v['ThumbnailCount'];
      if (w is! int ||
          h is! int ||
          cols is! int ||
          rows is! int ||
          ms is! int ||
          count is! int ||
          w < 32 ||
          w > 640 ||
          h < 16 ||
          h > 640 ||
          cols < 1 ||
          cols > 30 ||
          rows < 1 ||
          rows > 30 ||
          w * cols > 4096 ||
          h * rows > 4096 ||
          w * h * cols * rows > 12000000 ||
          ms < 100 ||
          ms > 600000 ||
          count < 1 ||
          count > 1000000 ||
          entry.key.toString() != '$w') {
        continue;
      }
      layouts.add(TrickplayLayout(w, h, cols, rows, ms, count));
    }
    layouts.sort((a, b) => a.width.compareTo(b.width));
    return layouts.isEmpty ? null : layouts.first;
  }

  ({int sheet, int column, int row})? frame(Duration time) {
    if (time.isNegative) return null;
    final index = time.inMilliseconds ~/ intervalMs;
    if (index >= count) return null;
    final perSheet = columns * rows;
    final within = index % perSheet;
    return (
      sheet: index ~/ perSheet,
      column: within % columns,
      row: within ~/ columns
    );
  }
}

/// One playback source only; changing source creates a new cache.
class TrickplayPreviewSource {
  TrickplayPreviewSource(this.layout, this.load);
  final TrickplayLayout layout;
  final Future<Uint8List?> Function(int) load;
  final _sheets = <int, Future<Uint8List?>>{};
  bool _loading = false;

  Future<Uint8List?> sheet(int index) async {
    final existing = _sheets[index];
    if (existing != null) return existing;
    if (_loading) return null;
    _loading = true;
    if (_sheets.length >= 2) _sheets.remove(_sheets.keys.first);
    try {
      final future = load(index);
      _sheets[index] = future;
      return await future;
    } catch (_) {
      _sheets.remove(index);
      return null;
    } finally {
      _loading = false;
    }
  }
}

class TrickplayPreview extends StatefulWidget {
  const TrickplayPreview(
      {super.key,
      required this.source,
      required this.time,
      required this.width});
  final TrickplayPreviewSource source;
  final Duration time;
  final double width;

  @override
  State<TrickplayPreview> createState() => _TrickplayPreviewState();
}

class _TrickplayPreviewState extends State<TrickplayPreview> {
  Timer? _timer;
  Uint8List? _bytes;
  int? _sheet;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant TrickplayPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.source.layout.frame(oldWidget.time)?.sheet !=
            widget.source.layout.frame(widget.time)?.sheet) {
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    _bytes = null;
    final source = widget.source;
    final sheet = source.layout.frame(widget.time)?.sheet;
    _sheet = sheet;
    if (sheet == null) return;
    _timer = Timer(const Duration(milliseconds: 150), () async {
      final bytes = await source.sheet(sheet);
      if (!mounted || _sheet != sheet || widget.source != source) return;
      if (bytes == null) {
        // A rapid move can select a new sheet while a previous one loads.
        // Retry only once; permanent misses stay time-only.
        _timer = Timer(const Duration(milliseconds: 250), () async {
          final again = await source.sheet(sheet);
          if (mounted && _sheet == sheet && widget.source == source) {
            setState(() => _bytes = again);
          }
        });
      } else {
        setState(() => _bytes = bytes);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final layout = widget.source.layout;
    final frame = layout.frame(widget.time);
    if (bytes == null || frame == null) return const SizedBox.shrink();
    final width = widget.width, height = width * layout.height / layout.width;
    return SizedBox(
        width: width,
        height: height,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: width * layout.columns,
            maxWidth: width * layout.columns,
            minHeight: height * layout.rows,
            maxHeight: height * layout.rows,
            child: Transform.translate(
              offset: Offset(-frame.column * width, -frame.row * height),
              child: Image.memory(bytes,
                  fit: BoxFit.fill,
                  gaplessPlayback: false,
                  cacheWidth: (width * layout.columns).ceil(),
                  errorBuilder: (context, error, stack) =>
                      const SizedBox.shrink()),
            ),
          ),
        ));
  }
}

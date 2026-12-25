import 'dart:io';

/// libmpv's native libass fonts are separate from Flutter's font fallback.
class MobileMpvSubtitleFont {
  const MobileMpvSubtitleFont(this.directory, this.family, this.release);

  final String directory, family;
  final Future<void> Function() release;

  static Future<MobileMpvSubtitleFont?> load() async {
    if (!Platform.isAndroid) return null;
    // Give libass only the font it needs, not the whole system font directory.
    const fonts = [
      ('NotoSansCJK-Regular.ttc', 'Noto Sans CJK SC'),
      ('NotoSansSC-Regular.otf', 'Noto Sans SC'),
      ('NotoSansSC-Regular.ttf', 'Noto Sans SC'),
    ];
    for (final (name, family) in fonts) {
      final path = '/system/fonts/$name';
      Directory? temporary;
      try {
        final font = await File(path).open();
        await font.close();
        final directory = temporary =
            await Directory.systemTemp.createTemp('cinema-mpv-font-');
        await Link('${directory.path}/$name').create(path);
        return MobileMpvSubtitleFont(directory.path, family, () async {
          await directory.delete(recursive: true);
        });
      } on FileSystemException {
        try {
          await temporary?.delete(recursive: true);
        } on FileSystemException {
          // The system may already have reclaimed its temporary files.
        }
      }
    }
    return null;
  }
}

/// Enables only libmpv's subtitle renderer, with reversible per-session options.
class MobileMpvHdrSubtitles {
  MobileMpvHdrSubtitles({
    required this.read,
    required this.write,
    required this.current,
    this.loadFont = MobileMpvSubtitleFont.load,
  });

  static const whiteNits = 300;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final bool Function() current;
  final Future<MobileMpvSubtitleFont?> Function() loadFont;
  final _saved = <String, String>{};
  MobileMpvSubtitleFont? _font;
  Future<bool>? _setup;
  bool active = false;

  Future<bool> enable() => _setup ??= _enable();

  Future<bool> _enable() async {
    try {
      final font = _font = await loadFont();
      if (font == null || !current()) return false;
      final options = {
        'sub-hdr-peak': '$whiteNits',
        'sub-fonts-dir': font.directory,
        'sub-font': font.family,
        // MediaKit already uses sub-ass=no for plain dialogue. Keep that
        // style policy; these options affect libass painting, not track timing.
        'sub-color': '#FFFFFF',
        'sub-outline-color': '#000000',
        'sub-outline-size': '1.1',
        'sub-shadow-offset': '0',
        'sub-border-style': 'outline-and-shadow',
        'sub-visibility': 'yes',
        'secondary-sub-visibility': 'yes',
      };
      for (final option in options.entries) {
        if (!current()) throw StateError('Native HDR route closed');
        final key = 'options/${option.key}';
        final previous = await read(key);
        if (previous.isEmpty &&
            option.key != 'sub-fonts-dir' &&
            option.key != 'sub-font') {
          throw StateError('libmpv option unavailable: ${option.key}');
        }
        _saved[key] = previous;
        await write(key, option.value);
        final applied = (await read(key)).trim();
        final matches = switch (option.key) {
          'sub-color' =>
            const {'#ffffff', '#ffffffff'}.contains(applied.toLowerCase()),
          'sub-outline-color' =>
            const {'#000000', '#ff000000'}.contains(applied.toLowerCase()),
          'sub-hdr-peak' ||
          'sub-outline-size' ||
          'sub-shadow-offset' =>
            ((double.tryParse(applied) ?? double.infinity) -
                        double.parse(option.value))
                    .abs() <
                .00001,
          _ => applied == option.value,
        };
        if (!matches) throw StateError('libmpv rejected ${option.key}');
      }
      if (current()) return active = true;
    } catch (_) {
      // A subtitle option must not prevent video from opening.
    }
    await _restore();
    return false;
  }

  Future<bool> close() async {
    await _setup;
    return _restore();
  }

  Future<bool> _restore() async {
    active = false;
    var restored = true;
    for (final option in _saved.entries.toList().reversed) {
      try {
        await write(option.key, option.value);
      } catch (_) {
        restored = false;
      }
    }
    _saved.clear();
    final font = _font;
    _font = null;
    try {
      await font?.release();
    } on FileSystemException {
      // A stale temporary font link does not affect playback.
    }
    return restored;
  }
}

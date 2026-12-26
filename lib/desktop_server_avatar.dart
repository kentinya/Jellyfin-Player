import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'cinema_glass.dart';
import 'jellyfin_api.dart';

class DesktopServerAvatar extends StatefulWidget {
  const DesktopServerAvatar({super.key, required this.api});

  final JellyfinApi api;

  @override
  State<DesktopServerAvatar> createState() => _DesktopServerAvatarState();
}

class _DesktopServerAvatarState extends State<DesktopServerAvatar> {
  final _abort = Completer<void>();
  Timer? _deadline;
  late final Future<Uint8List?> _avatar = _load();

  Future<Uint8List?> _load() async {
    _deadline = Timer(const Duration(seconds: 6), _cancel);
    try {
      return await widget.api
          .fetchCurrentUserAvatar(abortTrigger: _abort.future);
    } finally {
      _deadline?.cancel();
    }
  }

  void _cancel() {
    _deadline?.cancel();
    if (!_abort.isCompleted) _abort.complete();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final fallback = ColoredBox(
      color: palette.selection,
      child: Icon(Icons.person_rounded, size: 20, color: palette.foreground),
    );
    return SizedBox.square(
      dimension: 44,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: CinemaGlassPane(
          radius: 20,
          blur: true,
          shadow: false,
          opacity: palette.isDark ? .33 : .44,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: ClipOval(
              child: FutureBuilder<Uint8List?>(
                future: _avatar,
                builder: (_, result) => result.data == null
                    ? fallback
                    : Image.memory(
                        result.data!,
                        cacheWidth: 128,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, __, ___) => fallback,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

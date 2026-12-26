import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'cinema_glass.dart';

enum CinemaAppearance {
  light('浅色 · 晨雾玻璃', Icons.light_mode_outlined),
  dark('深色 · 午夜玻璃', Icons.dark_mode_outlined);

  const CinemaAppearance(this.label, this.icon);

  final String label;
  final IconData icon;

  CinemaGlassPalette get palette => switch (this) {
        CinemaAppearance.light => CinemaGlassPalette.light,
        CinemaAppearance.dark => CinemaGlassPalette.dark,
      };
}

/// Keep appearance independent of Jellyfin sessions and playback preferences.
class CinemaAppearanceScope extends StatefulWidget {
  const CinemaAppearanceScope({
    super.key,
    required this.child,
    this.storage = const FlutterSecureStorage(),
  });

  final Widget child;
  final FlutterSecureStorage storage;

  static CinemaAppearance of(BuildContext context) =>
      _AppearanceBinding.maybeOf(context)?.appearance ?? CinemaAppearance.dark;

  @override
  State<CinemaAppearanceScope> createState() => _CinemaAppearanceScopeState();
}

class _CinemaAppearanceScopeState extends State<CinemaAppearanceScope> {
  static const _storageKey = 'cinema_appearance_v1';
  CinemaAppearance _appearance = CinemaAppearance.dark;
  bool _changed = false;
  Future<void> _pending = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final value = await widget.storage.read(key: _storageKey);
      if (!mounted || _changed || value != CinemaAppearance.light.name) return;
      setState(() => _appearance = CinemaAppearance.light);
    } catch (_) {
      // The default remains available if local storage cannot be read.
    }
  }

  Future<bool> _select(CinemaAppearance appearance) async {
    _changed = true;
    setState(() => _appearance = appearance);
    final storage = widget.storage;
    final write = _pending
        .then((_) => storage.write(key: _storageKey, value: appearance.name));
    _pending = write.catchError((Object _) {});
    try {
      await write;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => _AppearanceBinding(
        appearance: _appearance,
        onSelect: _select,
        child: widget.child,
      );
}

class _AppearanceBinding extends InheritedWidget {
  const _AppearanceBinding({
    required this.appearance,
    required this.onSelect,
    required super.child,
  });

  final CinemaAppearance appearance;
  final Future<bool> Function(CinemaAppearance) onSelect;

  static _AppearanceBinding? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppearanceBinding>();

  @override
  bool updateShouldNotify(_AppearanceBinding oldWidget) =>
      appearance != oldWidget.appearance;
}

/// Apply the new browsing appearance to a route without recoloring the player
/// or its overlays, which use their own dark treatment for readability.
class CinemaThemed extends StatelessWidget {
  const CinemaThemed({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
        data: CinemaAppearanceScope.of(context).palette.theme,
        child: child,
      );
}

class CinemaAppearanceTile extends StatelessWidget {
  const CinemaAppearanceTile({super.key});

  @override
  Widget build(BuildContext context) {
    final binding = _AppearanceBinding.maybeOf(context);
    if (binding == null) return const SizedBox.shrink();
    return ListTile(
      leading:
          const CinemaSettingsGlyph(Icons.palette_rounded, Color(0xFFCB2866)),
      title: const Text('外观主题'),
      subtitle: Text(binding.appearance.label),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        final selected = await showDialog<CinemaAppearance>(
          context: context,
          builder: (context) => CinemaThemed(
            child: CinemaGlassDialog(
              title: const Text('外观主题'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final appearance in CinemaAppearance.values)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: _AppearanceSwatch(appearance: appearance),
                      title: Text(appearance.label),
                      selected: binding.appearance == appearance,
                      trailing: binding.appearance == appearance
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () => Navigator.pop(context, appearance),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
              ],
            ),
          ),
        );
        if (!context.mounted || selected == null) return;
        final saved = await binding.onSelect(selected);
        if (!saved && context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('当前主题已切换，但未能保存外观设置。')),
          );
        }
      },
    );
  }
}

class _AppearanceSwatch extends StatelessWidget {
  const _AppearanceSwatch({required this.appearance});

  final CinemaAppearance appearance;

  @override
  Widget build(BuildContext context) {
    final palette = appearance.palette;
    return Container(
      width: 42,
      height: 34,
      decoration: BoxDecoration(
        gradient: palette.canvasGradient,
        border: Border.all(color: palette.accent.withValues(alpha: .45)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(appearance.icon, size: 18, color: palette.accent),
    );
  }
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cinema_appearance.dart';
import 'cinema_glass.dart';

enum WindowCloseChoice { tray, exit }

Future<WindowCloseChoice?> showWindowCloseOptions(
  BuildContext context, {
  bool blur = true,
}) =>
    _showWindowCloseDialog<WindowCloseChoice>(
      context,
      blur: blur,
      icon: Icons.desktop_windows_outlined,
      title: '关闭 Jellyfin Cinema',
      message: '缩到托盘后，音乐会继续播放。点击托盘图标可恢复窗口。',
      actions: (context) => [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(WindowCloseChoice.exit),
          child: const Text('直接退出'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(WindowCloseChoice.tray),
          icon: const Icon(Icons.arrow_downward_rounded),
          label: const Text('最小化到托盘'),
        ),
      ],
    );

Future<void> showWindowCloseFailure(BuildContext context, {bool blur = true}) =>
    _showWindowCloseDialog<void>(
      context,
      blur: blur,
      icon: Icons.info_outline_rounded,
      title: '无法缩到托盘',
      message: '窗口已保留。你可以关闭此提示后再试，或者选择直接退出。',
      actions: (context) => [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('确定'),
        ),
      ],
    );

Future<T?> _showWindowCloseDialog<T>(
  BuildContext context, {
  required bool blur,
  required IconData icon,
  required String title,
  required String message,
  required List<Widget> Function(BuildContext) actions,
}) =>
    showDialog<T>(
      context: context,
      builder: (context) => CinemaThemed(
        child: Builder(builder: (context) {
          final palette = CinemaGlassPalette.of(context);
          return CinemaGlassDialog(
            blur: blur,
            title: Row(children: [
              Icon(icon, size: 22, color: palette.accent),
              const SizedBox(width: 10),
              Expanded(child: Text(title)),
            ]),
            content: Text(message),
            actions: actions(context),
          );
        }),
      ),
    );

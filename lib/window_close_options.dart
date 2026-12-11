// ignore: deprecated_member_use
import 'package:flutter/material.dart';

enum WindowCloseChoice { tray, exit }

Future<WindowCloseChoice?> showWindowCloseOptions(BuildContext context) =>
    showDialog<WindowCloseChoice>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.desktop_windows_outlined),
        title: const Text('关闭 Jellyfin Cinema'),
        content: const Text('缩到托盘后，音乐会继续播放。点击托盘图标可恢复窗口。'),
        actions: [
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
      ),
    );

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/session_store.dart';

import 'mobile_source_policy.dart';

class MobilePlaybackPreferences {
  static const _key = 'mobile_video_source_policy_v1';
  static const _sessions = SecureSessionStore();

  static Future<MobileSourceMode> load() async {
    try {
      final saved = await _sessions.storage.read(key: _key);
      return MobileSourceMode.values.firstWhere(
        (mode) => mode.name == saved,
        orElse: () => MobileSourceMode.originalOnly,
      );
    } catch (_) {
      return MobileSourceMode.originalOnly;
    }
  }

  static Future<bool> save(MobileSourceMode mode) async {
    try {
      await _sessions.storage.write(key: _key, value: mode.name);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<MobileSourceMode?> choose(
    BuildContext context,
    MobileSourceMode current,
  ) =>
      showModalBottomSheet<MobileSourceMode>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                title:
                    Text('播放策略', style: Theme.of(sheet).textTheme.titleLarge),
                subtitle: const Text('仅对本设备新打开的视频生效。'),
              ),
              for (final mode in MobileSourceMode.values)
                ListTile(
                  title: Text(mode.label),
                  subtitle: Text(switch (mode) {
                    MobileSourceMode.originalOnly => '仅直放，不请求服务端转码。',
                    MobileSourceMode.originalPreferred =>
                      '优先原片；确有需要时允许使用服务端提供的兼容流。',
                    MobileSourceMode.smooth => '请求约 12 Mbps 的兼容流；仍受服务器播放权限约束。',
                  }),
                  selected: mode == current,
                  trailing: mode == current ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.of(sheet).pop(mode),
                ),
            ]),
          ),
        ),
      );
}

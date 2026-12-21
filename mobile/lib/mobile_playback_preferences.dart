import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/session_store.dart';

import 'mobile_source_policy.dart';
import 'mobile_advanced_audio.dart';
import 'mobile_startup_plan.dart';

class MobilePlaybackPreferences {
  static const _key = 'mobile_video_source_policy_v1';
  static const _audioKey = 'mobile_video_audio_output_v1';
  static const _cacheKey = 'mobile_video_high_bitrate_cache_v1';
  static const _decoderKey = 'mobile_video_decoder_choice';
  static const _sessions = SecureSessionStore();

  static Future<MobileDecoderChoice> loadDecoder() async {
    try {
      final saved = await _sessions.storage.read(key: _decoderKey);
      final choice = MobileDecoderChoice.fromStoredValue(saved);
      if (saved == 'hardware' || saved == 'software') {
        await saveDecoder(choice);
      }
      return choice;
    } on Exception catch (error) {
      debugPrint('Could not read the mobile video decoder preference: ${error.runtimeType}');
      return MobileDecoderChoice.auto;
    }
  }

  static Future<bool> saveDecoder(MobileDecoderChoice choice) async {
    try {
      await _sessions.storage.write(key: _decoderKey, value: choice.storedValue);
      return true;
    } on Exception catch (error) {
      debugPrint('Could not save the mobile video decoder preference: ${error.runtimeType}');
      return false;
    }
  }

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

  static Future<MobileAudioOutput> loadAudioOutput() async {
    try {
      final value = await _sessions.storage.read(key: _audioKey);
      return value == MobileAudioOutput.hdmi.name
          ? MobileAudioOutput.hdmi
          : MobileAudioOutput.pcm;
    } catch (_) {
      return MobileAudioOutput.pcm;
    }
  }

  static Future<bool> saveAudioOutput(MobileAudioOutput value) async {
    try {
      await _sessions.storage.write(key: _audioKey, value: value.name);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<MobileAudioOutput?> chooseAudio(
          BuildContext context, MobileAudioOutput current) =>
      showModalBottomSheet<MobileAudioOutput>(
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
                    Text('高级音频', style: Theme.of(sheet).textTheme.titleLarge),
                subtitle: const Text('仅对随后打开的视频生效，不改变原画策略。'),
              ),
              for (final mode in MobileAudioOutput.values)
                ListTile(
                  title: Text(mode.label),
                  subtitle: Text(mode == MobileAudioOutput.pcm
                      ? '默认。播放器解码，系统按扬声器、耳机或接收器能力输出。'
                      : 'Android 13+。仅当前 HDMI 路由、音轨和播放内核都支持时直通；否则解码为 PCM。'),
                  selected: current == mode,
                  trailing: current == mode ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(sheet, mode),
                ),
            ]),
          ),
        ),
      );

  static Future<bool> loadHighBitrateCache() async {
    try {
      return await _sessions.storage.read(key: _cacheKey) == 'on';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> saveHighBitrateCache(bool enabled) async {
    try {
      await _sessions.storage.write(
        key: _cacheKey,
        value: enabled ? 'on' : 'off',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool?> chooseCache(BuildContext context, bool enabled) =>
      showModalBottomSheet<bool>(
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
                    Text('视频缓存', style: Theme.of(sheet).textTheme.titleLarge),
                subtitle: const Text('仅对随后打开的网络视频生效。'),
              ),
              ListTile(
                title: const Text('默认缓存'),
                selected: !enabled,
                trailing: !enabled ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(sheet, false),
              ),
              ListTile(
                title: const Text('高码率缓存'),
                subtitle: const Text('允许提前缓存更多数据。设备内存不足时保留默认，不额外等待起播。'),
                selected: enabled,
                trailing: enabled ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(sheet, true),
              ),
            ]),
          ),
        ),
      );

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

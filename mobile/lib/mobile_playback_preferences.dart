import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/session_store.dart';
import 'package:jellyfin_universal_player/video_buffer_profile.dart';

import 'mobile_advanced_audio.dart';
import 'mobile_menu_page.dart';
import 'mobile_page_route.dart';
import 'mobile_startup_plan.dart';

class MobilePlaybackPreferences {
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
      debugPrint(
          'Could not read the mobile video decoder preference: ${error.runtimeType}');
      return MobileDecoderChoice.auto;
    }
  }

  static Future<bool> saveDecoder(MobileDecoderChoice choice) async {
    try {
      await _sessions.storage
          .write(key: _decoderKey, value: choice.storedValue);
      return true;
    } on Exception catch (error) {
      debugPrint(
          'Could not save the mobile video decoder preference: ${error.runtimeType}');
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
      pushMobilePage<MobileAudioOutput>(
        context,
        (page) => MobileMenuPage(
          title: '高级音频',
          children: [
            const ListTile(title: Text('仅对随后打开的视频生效，不改变原画策略。')),
            for (final mode in MobileAudioOutput.values)
              ListTile(
                title: Text(mode.label),
                subtitle: Text(mode == MobileAudioOutput.pcm
                    ? '默认。播放器解码，系统按扬声器、耳机或接收器能力输出。'
                    : 'Android 13+。仅当前 HDMI 路由、音轨和播放内核都支持时直通；否则解码为 PCM。'),
                selected: current == mode,
                trailing: current == mode ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(page, mode),
              ),
          ],
        ),
      );

  static Future<int?> loadVideoCacheMiB() async {
    try {
      final stored = await _sessions.storage.read(key: _cacheKey);
      // Upgrade the previous on/off preference without changing defaults.
      if (stored == 'on') return VideoBufferProfile.legacyMiB;
      final size = int.tryParse(stored ?? '');
      return VideoBufferProfile.isValid(size) ? size : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> saveVideoCacheMiB(int? size) async {
    if (size != null && !VideoBufferProfile.isValid(size)) return false;
    try {
      await _sessions.storage
          .write(key: _cacheKey, value: size?.toString() ?? 'off');
      return true;
    } catch (_) {
      return false;
    }
  }

  // A null route result cancels; a result with a null size restores defaults.
  static Future<({int? sizeMiB})?> chooseCache(
          BuildContext context, int? sizeMiB) =>
      pushMobilePage(context, (_) => _MobileVideoCachePage(initial: sizeMiB));
}

class _MobileVideoCachePage extends StatefulWidget {
  const _MobileVideoCachePage({required this.initial});

  final int? initial;

  @override
  State<_MobileVideoCachePage> createState() => _MobileVideoCachePageState();
}

class _MobileVideoCachePageState extends State<_MobileVideoCachePage> {
  final _form = GlobalKey<FormState>();
  late final _size = TextEditingController(text: widget.initial?.toString());

  @override
  void dispose() {
    _size.dispose();
    super.dispose();
  }

  void _save(int? size) => Navigator.pop(context, (sizeMiB: size));

  void _submit() {
    if (_form.currentState!.validate()) _save(int.parse(_size.text));
  }

  @override
  Widget build(BuildContext context) => MobileMenuPage(
        title: '视频缓存',
        children: [
          CinemaSettingsGroup(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _form,
                child: TextFormField(
                  controller: _size,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '预读缓存上限（MiB）',
                    helperText: '1–${VideoBufferProfile.maxMiB} MiB，下次打开网络视频生效。'
                        'Android 会按可用内存限制缓存，内存不足时使用默认值。',
                    helperMaxLines: 4,
                  ),
                  validator: (value) =>
                      VideoBufferProfile.isValid(int.tryParse(value ?? ''))
                          ? null
                          : '请输入 1–${VideoBufferProfile.maxMiB} 的整数',
                  onFieldSubmitted: (_) => _submit(),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                  onPressed: () => _save(null), child: const Text('恢复默认')),
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消')),
              FilledButton(onPressed: _submit, child: const Text('保存')),
            ],
          ),
        ],
      );
}

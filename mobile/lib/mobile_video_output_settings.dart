import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/session_store.dart';

enum MobileVideoOutputPath { directSurface, pictureProcessing, sdrToHdr }

class MobileVideoOutputSettings {
  const MobileVideoOutputSettings({
    this.pictureProcessing = false,
    this.sdrToHdr = false,
  });

  final bool pictureProcessing;
  final bool sdrToHdr;

  MobileVideoOutputPath pathFor({required bool sdrSource}) {
    if (sdrToHdr && sdrSource) return MobileVideoOutputPath.sdrToHdr;
    return pictureProcessing
        ? MobileVideoOutputPath.pictureProcessing
        : MobileVideoOutputPath.directSurface;
  }

  static const _store = SecureSessionStore();
  static const _key = 'mobile_video_output_v1';

  static MobileVideoOutputSettings decode(String? value) =>
      MobileVideoOutputSettings(
        pictureProcessing: const {'10', '11'}.contains(value),
        sdrToHdr: const {'01', '11'}.contains(value),
      );

  String encode() => '${pictureProcessing ? 1 : 0}${sdrToHdr ? 1 : 0}';

  static Future<MobileVideoOutputSettings> load() async {
    try {
      return decode(await _store.storage.read(key: _key));
    } catch (_) {
      return const MobileVideoOutputSettings();
    }
  }

  Future<bool> save() async {
    try {
      await _store.storage.write(key: _key, value: encode());
      return true;
    } catch (_) {
      return false;
    }
  }
}

class MobileVideoOutputSettingsPage extends StatefulWidget {
  const MobileVideoOutputSettingsPage({super.key, required this.initial});
  final MobileVideoOutputSettings initial;

  @override
  State<MobileVideoOutputSettingsPage> createState() =>
      _MobileVideoOutputSettingsPageState();
}

class _MobileVideoOutputSettingsPageState extends State<MobileVideoOutputSettingsPage> {
  late bool _picture = widget.initial.pictureProcessing;
  late bool _sdrToHdr = widget.initial.sdrToHdr;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('视频输出设置')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              children: [
                const ListTile(
                  leading: Icon(Icons.personal_video_outlined),
                  title: Text('默认使用 Android 原生直出'),
                  subtitle: Text('不自动切换解码路径或请求转码。设置在下次打开视频时生效。'),
                ),
                const Divider(),
                SwitchListTile(
                  title: const Text('开启画质处理'),
                  subtitle: const Text('读回画面后进行缩放和色度处理，可能增加耗电。'),
                  value: _picture,
                  onChanged: (value) => setState(() => _picture = value),
                ),
                SwitchListTile(
                  title: const Text('SDR 转 HDR'),
                  subtitle: const Text('仅处理 SDR 片源，需要设备支持实际 HDR 输出。'),
                  value: _sdrToHdr,
                  onChanged: (value) => setState(() => _sdrToHdr = value),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    context,
                    MobileVideoOutputSettings(
                      pictureProcessing: _picture,
                      sdrToHdr: _sdrToHdr,
                    ),
                  ),
                  child: const Text('保存'),
                ),
              ],
            ),
          ),
        ),
      );
}

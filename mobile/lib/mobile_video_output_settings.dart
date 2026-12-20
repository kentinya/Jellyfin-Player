import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/session_store.dart';

class MobileVideoOutputSettings {
  const MobileVideoOutputSettings({
    this.pictureProcessing = false,
    this.sdrToHdr = false,
  });

  final bool pictureProcessing;
  final bool sdrToHdr;

  static const _store = SecureSessionStore();
  static const _key = 'mobile_video_output_v1';

  static MobileVideoOutputSettings decode(String? value) =>
      MobileVideoOutputSettings(
        pictureProcessing: value?.startsWith('1') == true,
        sdrToHdr: value != null && value.length >= 2 && value[1] == '1',
      );

  String encode() =>
      '${pictureProcessing ? 1 : 0}${sdrToHdr ? 1 : 0}';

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

class _MobileVideoOutputSettingsPageState
    extends State<MobileVideoOutputSettingsPage> {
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
              title: Text('关闭画质处理时优先使用 Media3'),
              subtitle: Text('Media3 起播失败后，使用 libmpv 重播原片一次。设置在下次打开视频时生效。'),
            ),
            const Divider(),
            SwitchListTile(
              title: const Text('开启画质处理'),
              subtitle: const Text('使用 mpv 进行缩放和色度处理；同时开启 SDR 转 HDR 时仍使用 mpv。'),
              value: _picture,
              onChanged: (value) => setState(() => _picture = value),
            ),
            SwitchListTile(
              title: const Text('SDR 转 HDR'),
              subtitle: const Text('仅转换 SDR 片源。屏幕不支持 PQ 时继续使用 SDR。'),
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

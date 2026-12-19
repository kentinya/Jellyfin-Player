import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/session_store.dart';

enum MobileVideoOutputPath { directSurface, pictureProcessing, sdrToHdr }

class MobileVideoOutputSettings {
  const MobileVideoOutputSettings({
    this.pictureProcessing = false,
    this.sdrToHdr = false,
    this.allowHdrServerTranscode = false,
  });

  final bool pictureProcessing;
  final bool sdrToHdr;
  final bool allowHdrServerTranscode;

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
        pictureProcessing: value?.startsWith('1') == true,
        sdrToHdr: value != null && value.length >= 2 && value[1] == '1',
        allowHdrServerTranscode: value?.length == 3 && value![2] == '1',
      );

  String encode() =>
      '${pictureProcessing ? 1 : 0}${sdrToHdr ? 1 : 0}'
      '${allowHdrServerTranscode ? '1' : ''}';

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
  late bool _serverTranscode = widget.initial.allowHdrServerTranscode;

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
              subtitle: Text('HDR 可在本机映射到 SDR；是否软解由你在播放页选择。设置在下次打开视频时生效。'),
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
              subtitle: const Text('仅处理硬解的 SDR 片源，需要设备支持实际 HDR 输出。'),
              value: _sdrToHdr,
              onChanged: (value) => setState(() => _sdrToHdr = value),
            ),
            SwitchListTile(
              title: const Text('允许 HDR 服务器转 SDR'),
              subtitle: const Text('本机无法播放 HDR 原片时才请求 Jellyfin 转码；默认关闭。'),
              value: _serverTranscode,
              onChanged: (value) => setState(() => _serverTranscode = value),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                MobileVideoOutputSettings(
                  pictureProcessing: _picture,
                  sdrToHdr: _sdrToHdr,
                  allowHdrServerTranscode: _serverTranscode,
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

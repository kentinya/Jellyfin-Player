import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/session_store.dart';

import 'mobile_hdr_luminance.dart';

class MobileVideoOutputSettings {
  const MobileVideoOutputSettings({
    this.pictureProcessing = false,
    this.sdrToHdr = false,
    this.hdrPeakOverrideNits,
    this.matchRefreshRate = false,
  });

  final bool pictureProcessing;
  final bool sdrToHdr;
  final int? hdrPeakOverrideNits;
  final bool matchRefreshRate;

  static const _store = SecureSessionStore();
  static const _key = 'mobile_video_output_v1';

  static MobileVideoOutputSettings decode(String? value) {
    final parts = (value ?? '').split(';');
    final base = parts.first;
    return MobileVideoOutputSettings(
      pictureProcessing: base.startsWith('1'),
      sdrToHdr: base.length >= 2 && base[1] == '1',
      // The delimiter distinguishes the new field from the legacy third flag.
      hdrPeakOverrideNits: base.length > 3 && base.startsWith(':', 2)
          ? MobileHdrTargetPeak.parseManual(base.substring(3))
          : null,
      matchRefreshRate: parts.skip(1).contains('refresh'),
    );
  }

  String encode() => '${pictureProcessing ? 1 : 0}${sdrToHdr ? 1 : 0}'
      '${MobileHdrTargetPeak.isValid(hdrPeakOverrideNits) ? ':$hdrPeakOverrideNits' : ''}'
      '${matchRefreshRate ? ';refresh' : ''}';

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
  late bool _matchRefreshRate = widget.initial.matchRefreshRate;
  final _form = GlobalKey<FormState>();
  late final _hdrPeak = TextEditingController(
    text: widget.initial.hdrPeakOverrideNits?.toString() ?? '',
  );

  @override
  void dispose() {
    _hdrPeak.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('视频输出设置')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Form(
              key: _form,
              child: ListView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                children: [
                  const ListTile(
                    leading: Icon(Icons.personal_video_outlined),
                    title: Text('普通原片默认优先使用 Media3'),
                    subtitle:
                        Text('需要画质处理或 SDR 转 HDR 时使用 libmpv。设置在下次打开视频时生效。'),
                  ),
                  const Divider(),
                  SwitchListTile(
                    title: const Text('开启画质处理'),
                    subtitle: const Text('使用 gpu-next 进行缩放和色度处理。'),
                    value: _picture,
                    onChanged: (value) => setState(() => _picture = value),
                  ),
                  SwitchListTile(
                    title: const Text('SDR 转 HDR'),
                    subtitle: const Text(
                        '由 gpu-next 转换 SDR 片源并输出 10 位 PQ。屏幕不支持 PQ 时继续以 SDR 播放。'),
                    value: _sdrToHdr,
                    onChanged: (value) => setState(() => _sdrToHdr = value),
                  ),
                  SwitchListTile(
                    title: const Text('匹配视频刷新率'),
                    subtitle:
                        const Text('全屏播放时请求匹配帧率的显示模式。由系统决定是否切换，切换时可能短暂黑屏。'),
                    value: _matchRefreshRate,
                    onChanged: (value) =>
                        setState(() => _matchRefreshRate = value),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _hdrPeak,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'HDR 峰值亮度校准',
                      suffixText: 'nit',
                      helperText:
                          '仅用于 libmpv HDR 输出。留空跟随当前屏幕，读数无效时使用 ${MobileHdrTargetPeak.fallbackNits} nit。',
                      helperMaxLines: 3,
                    ),
                    validator: (value) {
                      final text = value?.trim() ?? '';
                      if (text.isEmpty ||
                          MobileHdrTargetPeak.parseManual(text) != null) {
                        return null;
                      }
                      return '请输入 ${MobileHdrTargetPeak.minNits}–${MobileHdrTargetPeak.maxNits} 之间的整数，或留空。';
                    },
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () {
                      if (!_form.currentState!.validate()) return;
                      Navigator.pop(
                        context,
                        MobileVideoOutputSettings(
                          pictureProcessing: _picture,
                          sdrToHdr: _sdrToHdr,
                          matchRefreshRate: _matchRefreshRate,
                          hdrPeakOverrideNits:
                              MobileHdrTargetPeak.parseManual(_hdrPeak.text),
                        ),
                      );
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

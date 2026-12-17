import 'package:flutter/material.dart';

import 'mobile_picture_quality.dart';

class MobilePicturePanel extends StatefulWidget {
  const MobilePicturePanel({super.key, required this.tuning});
  final MobilePictureQuality? tuning;

  @override
  State<MobilePicturePanel> createState() => _MobilePicturePanelState();
}

class _MobilePicturePanelState extends State<MobilePicturePanel> {
  late Future<MobilePictureSnapshot?> _loading =
      widget.tuning?.snapshot() ?? Future.value();
  bool _busy = false;
  String? _note;

  Future<void> _apply(MobilePictureOptions options,
      {bool restore = false}) async {
    if (_busy || widget.tuning == null) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    final result = await widget.tuning!.apply(options, restoreDefault: restore);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = switch (result) {
        MobilePictureResult.applied => restore ? '已恢复本次播放的默认设置' : '已应用于当前画面',
        MobilePictureResult.rolledBack => '这组设置不受支持，已还原上一步',
        MobilePictureResult.unsupported => '当前播放路径或画面尺寸不支持此设置',
        MobilePictureResult.uncertain => '未能确认已还原，可重开视频恢复默认',
      };
      _loading = widget.tuning!.snapshot();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<MobilePictureSnapshot?>(
      future: _loading,
      builder: (context, result) {
        if (result.connectionState == ConnectionState.waiting &&
            !result.hasData) {
          return const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final state = result.data;
        if (state == null) {
          return const ListTile(
              title: Text('当前输出不开放画质算法'),
              subtitle: Text('原生 HDR 或杜比直出会绕过这组算法。不为调画质自动换内核、降级或转码。'));
        }
        return ListView(
          shrinkWrap: true,
          primary: false,
          padding: const EdgeInsets.fromLTRB(13, 0, 13, 10),
          children: [
            const Text('仅影响这次播放。细节档更耗 GPU。'),
            const SizedBox(height: 5),
            Wrap(spacing: 7, runSpacing: 4, children: [
              ActionChip(
                label: const Text('恢复默认'),
                onPressed: _busy ? null : () => _apply(const {}, restore: true),
              ),
              for (final preset in MobilePicturePreset.values)
                ActionChip(
                  label: Text(preset.label),
                  tooltip: preset.description,
                  onPressed: _busy
                      ? null
                      : () => _apply({...state.original, ...preset.options}),
                ),
            ]),
            const SizedBox(height: 3),
            for (final field in MobilePictureField.values)
              ListTile(
                dense: true,
                minTileHeight: 40,
                contentPadding: EdgeInsets.zero,
                title: Text(field.label),
                trailing: DropdownButton<String>(
                  value: state.actual[field] == state.original[field]
                      ? ''
                      : state.actual[field] ?? '',
                  onChanged: _busy
                      ? null
                      : (value) {
                          if (value != null) {
                            _apply({
                              field:
                                  value.isEmpty ? state.original[field]! : value
                            });
                          }
                        },
                  items: [
                    const DropdownMenuItem(value: '', child: Text('默认')),
                    for (final option in field.choices.entries)
                      DropdownMenuItem(
                          value: option.key, child: Text(option.value)),
                    if (state.actual[field] != state.original[field] &&
                        state.actual[field]?.isNotEmpty == true &&
                        !field.choices.containsKey(state.actual[field]))
                      DropdownMenuItem(
                          value: state.actual[field], child: const Text('其他')),
                  ],
                ),
              ),
            if (state.target case final dimensions?)
              Text('按画面大小缩放：${dimensions.width} × ${dimensions.height}'),
            if (_note case final text?) Text(text),
          ],
        );
      });
}

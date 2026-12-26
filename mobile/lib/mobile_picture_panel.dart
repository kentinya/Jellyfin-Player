import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/video_tone_mapping.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_path.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_session.dart';

import 'mobile_picture_quality.dart';
import 'mobile_picture_shader.dart';

class MobilePicturePanel extends StatefulWidget {
  const MobilePicturePanel({
    super.key,
    required this.tuning,
    this.toneMapping,
    this.pickShader = MobilePictureShader.pick,
  });
  final MobilePictureQuality? tuning;
  final VideoToneMappingSession? toneMapping;
  final Future<MobilePictureShader?> Function() pickShader;

  @override
  State<MobilePicturePanel> createState() => _MobilePicturePanelState();
}

class _MobilePicturePanelState extends State<MobilePicturePanel> {
  late Future<MobilePictureSnapshot?> _loading =
      widget.tuning?.snapshot() ?? Future.value();
  bool _busy = false;
  String? _note;

  Future<void> _run(
      Future<String?> Function(MobilePictureQuality) action) async {
    final tuning = widget.tuning;
    if (_busy || tuning == null) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    String? note;
    try {
      note = await action(tuning);
    } catch (_) {
      note = '画质设置未能完成，请重试。';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = note;
      _loading = tuning.snapshot();
    });
  }

  Future<void> _apply(MobilePictureOptions options, {bool restore = false}) =>
      _run((tuning) async {
        final result = await tuning.apply(options, restoreDefault: restore);
        return switch (result) {
          MobilePictureResult.applied => restore ? '已恢复本次播放的默认设置' : '已应用于当前画面',
          MobilePictureResult.rolledBack => '这组设置不受支持，已还原上一步',
          MobilePictureResult.unsupported => '当前播放路径或画面尺寸不支持此设置',
          MobilePictureResult.uncertain => '未能确认已还原，可重开视频恢复默认',
        };
      });

  Future<void> _pickShader() => _run((tuning) async {
        MobilePictureShader? shader;
        try {
          shader = await widget.pickShader();
        } catch (_) {
          return '无法读取 Shader，请选择不超过 1 MB 的 mpv .glsl 或 .hook 文件。';
        }
        if (shader == null) return null;
        if (!mounted) {
          await shader.release();
          return null;
        }
        final result = await tuning.installShader(shader);
        return switch (result) {
          MobilePictureResult.applied => '已配置 Shader，是否执行取决于当前画面。',
          MobilePictureResult.rolledBack => 'Shader 未加载，保留极致档。',
          MobilePictureResult.unsupported => '当前画面不支持加载 Shader。',
          MobilePictureResult.uncertain => '未能确认 Shader 已停用，可重新打开视频。',
        };
      });

  Future<void> _removeShader() => _run((tuning) async {
        final result = await tuning.removeShader();
        return result == MobilePictureResult.applied
            ? '已停用 Shader'
            : '未能确认 Shader 已停用，可重新打开视频。';
      });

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
          if (widget.toneMapping case final session?) {
            return ListView(
              shrinkWrap: true,
              primary: false,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              children: [_MobileToneMappingControl(session: session)],
            );
          }
          return const ListTile(
              title: Text('当前输出不开放画质算法'),
              subtitle: Text('此处只调本地渲染算法，不为调画质自动换内核、降级或转码。'));
        }
        final preset = state.preset;
        return ListView(
          shrinkWrap: true,
          primary: false,
          padding: const EdgeInsets.fromLTRB(13, 0, 13, 10),
          children: [
            if (widget.toneMapping case final session?)
              _MobileToneMappingControl(session: session)
            else
              const ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('HDR 色调映射'),
                subtitle: Text('当前输出不是可调的本地 gpu-next 路径。'),
              ),
            const Text('仅影响这次播放。高画质和极致可能增加 GPU 负担。'),
            const SizedBox(height: 5),
            Wrap(spacing: 7, runSpacing: 4, children: [
              ActionChip(
                label: const Text('恢复默认'),
                onPressed: _busy ? null : () => _apply(const {}, restore: true),
              ),
              for (final choice in MobilePicturePreset.values)
                Tooltip(
                  message: choice.description,
                  child: ChoiceChip(
                    label: Text(choice.label),
                    selected: choice == preset,
                    onSelected: _busy ? null : (_) => _apply(choice.options),
                  ),
                ),
            ]),
            if (widget.tuning case final tuning? when tuning.supportsShader)
              ValueListenableBuilder(
                valueListenable: tuning.shaderName,
                builder: (context, name, _) =>
                    name == null && preset != MobilePicturePreset.ultimate
                        ? const SizedBox.shrink()
                        : ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: const Text('第三方 Shader'),
                            subtitle: Text(name ?? '默认关闭，仅从本地选择信任的文件'),
                            trailing: TextButton(
                              onPressed: _busy
                                  ? null
                                  : name == null
                                      ? _pickShader
                                      : _removeShader,
                              child: Text(name == null ? '选择文件' : '停用'),
                            ),
                          ),
              ),
            const SizedBox(height: 3),
            for (final field in MobilePictureField.manual)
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

class _MobileToneMappingControl extends StatefulWidget {
  const _MobileToneMappingControl({required this.session});
  final VideoToneMappingSession session;

  @override
  State<_MobileToneMappingControl> createState() =>
      _MobileToneMappingControlState();
}

class _MobileToneMappingControlState extends State<_MobileToneMappingControl> {
  late var _updates = widget.session.updates(current: () => mounted);
  bool _busy = false;
  String? _note;

  Future<void> _select(
      VideoToneMapping choice, VideoToneMappingPath path) async {
    if (_busy) return;
    final session = widget.session;
    setState(() => _busy = true);
    final applied = await session.select(choice, path, current: () => mounted);
    session.watchOverride(current: () => true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _updates = session.updates(current: () => mounted);
      _note = applied ? null : '渲染路径已变化或设置未确认，请重试。';
    });
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<VideoToneMappingSnapshot>(
        stream: _updates,
        builder: (context, state) {
          final tone = state.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (tone?.path.label case final path?) Text('当前路径：$path'),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('HDR 色调映射'),
                subtitle: Text(tone == null
                    ? '正在读取渲染目标…'
                    : tone.choices.isEmpty
                        ? tone.unavailableReason
                        : '仅影响这次播放'),
                trailing: tone == null || tone.choices.isEmpty
                    ? null
                    : DropdownButton<VideoToneMapping>(
                        value: tone.choices.where(tone.selected).firstOrNull,
                        hint: Text(VideoToneMapping.settingLabel(tone.actual) ??
                            '未确认'),
                        onChanged: _busy
                            ? null
                            : (choice) {
                                if (choice != null) _select(choice, tone.path);
                              },
                        items: [
                          for (final choice in tone.choices)
                            DropdownMenuItem(
                                value: choice, child: Text(choice.label)),
                        ],
                      ),
              ),
              if (_note case final note?) Text(note),
            ],
          );
        },
      );
}

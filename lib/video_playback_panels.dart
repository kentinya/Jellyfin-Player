// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'cinema_glass.dart';
import 'episode_browser.dart';
import 'jellyfin_api.dart';
import 'track_labels.dart';
import 'video_audio_timing.dart';
import 'video_audio_device.dart';
import 'video_chroma_scaling.dart';
import 'video_chapters.dart';
import 'video_debanding.dart';
import 'video_dithering.dart';
import 'video_downscaling.dart';
import 'video_gamut_mapping.dart';
import 'video_picture_preset.dart';
import 'video_tone_mapping.dart';
import 'video_tone_mapping_path.dart';
import 'video_tone_mapping_session.dart';
import 'video_upscaling.dart';

// These panel builders display playback state supplied by the page. They
// never mutate the player or its preferences directly.
Widget buildPlaybackEpisodePanel(
  BuildContext ctx, {
  required JellyfinApi api,
  required JellyfinItem current,
  required Future<List<JellyfinItem>> Function() load,
}) =>
    Column(children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
          child: Row(children: [
            const Expanded(
                child: Text('选集',
                    style:
                        TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
            IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close)),
          ])),
      Expanded(
          child: EpisodeBrowser(
              api: api,
              current: current,
              load: load,
              onSelect: (episode) => Navigator.pop(ctx, episode))),
    ]);

Widget buildPlaybackAudioPanel(
  BuildContext ctx, {
  required List<AudioTrack> available,
  required String selectedId,
  required PlaybackPlan? metadataPlan,
  required Future<void> Function(AudioTrack) onSelect,
}) =>
    _trackSheet(ctx, title: '音频', subtitle: '选择声音语言与声道', children: [
      _trackOption(ctx,
          title: '自动选择',
          detail: '由播放器选择默认音轨',
          icon: Icons.auto_awesome_rounded,
          selected: selectedId == 'auto', onTap: () async {
        await onSelect(AudioTrack.auto());
        if (ctx.mounted) Navigator.pop(ctx);
      }),
      if (available.isEmpty) _trackEmpty(ctx, '当前媒体没有可切换的音轨'),
      for (var i = 0; i < available.length; i++)
        _audioTrackTile(
            ctx, available[i], i + 1, selectedId, metadataPlan, onSelect),
    ]);

Widget _audioTrackTile(
    BuildContext ctx,
    AudioTrack track,
    int number,
    String selectedId,
    PlaybackPlan? metadataPlan,
    Future<void> Function(AudioTrack) onSelect) {
  final metadata = metadataPlan?.matchTrack('Audio',
      title: track.title,
      language: track.language,
      codec: track.codec,
      channelCount: track.channelscount);
  final name = trackName(
      title: metadata?.displayTitle ?? track.title ?? metadata?.title,
      language: track.language ?? metadata?.language,
      fallback: '未标注语言');
  final details = [
    if ((track.codec ?? metadata?.codec)?.isNotEmpty == true)
      (track.codec ?? metadata!.codec!).toUpperCase(),
    if ((track.channels ?? metadata?.channels)?.isNotEmpty == true)
      (track.channels ?? metadata!.channels!),
    if ((track.channelscount ?? metadata?.channelCount) != null)
      '${track.channelscount ?? metadata?.channelCount} 声道',
    if ((track.samplerate ?? metadata?.sampleRate) != null)
      '${((track.samplerate ?? metadata?.sampleRate)! / 1000).toStringAsFixed(1)} kHz',
    if ((track.bitrate ?? metadata?.bitRate) != null)
      '${((track.bitrate ?? metadata?.bitRate)! / 1000).round()} kbps',
    if (track.isDefault == true || metadata?.isDefault == true) '默认',
  ].join(' · ');
  return _trackOption(ctx,
      title: name,
      detail: details,
      index: number,
      icon: Icons.graphic_eq_rounded,
      selected: selectedId == track.id, onTap: () async {
    await onSelect(track);
    if (ctx.mounted) Navigator.pop(ctx);
  });
}

Widget buildPlaybackSubtitlePanel(
  BuildContext ctx, {
  required List<SubtitleTrack> available,
  required String selectedId,
  required PlaybackPlan? metadataPlan,
  required List<ExternalSubtitle> externalSubtitles,
  required Future<void> Function(SubtitleTrack) onSelect,
  required Future<void> Function(ExternalSubtitle) onExternal,
}) =>
    _trackSheet(ctx, title: '字幕', subtitle: '选择画面字幕', children: [
      _trackOption(ctx,
          title: '关闭字幕',
          detail: '不显示字幕',
          icon: Icons.subtitles_off_rounded,
          selected: selectedId == 'no', onTap: () async {
        await onSelect(SubtitleTrack.no());
        if (ctx.mounted) Navigator.pop(ctx);
      }),
      _trackOption(ctx,
          title: '自动选择',
          detail: '使用媒体文件的默认字幕',
          icon: Icons.auto_awesome_rounded,
          selected: selectedId == 'auto', onTap: () async {
        await onSelect(SubtitleTrack.auto());
        if (ctx.mounted) Navigator.pop(ctx);
      }),
      if (available.isNotEmpty) _trackSection(ctx, '内嵌字幕'),
      if (available.isEmpty) _trackEmpty(ctx, '当前媒体没有内嵌字幕'),
      for (var i = 0; i < available.length; i++)
        _subtitleTrackTile(
            ctx, available[i], i + 1, selectedId, metadataPlan, onSelect),
      if (externalSubtitles.isNotEmpty) ...[
        _trackSection(ctx, '外置字幕'),
        for (final subtitle in externalSubtitles)
          _trackOption(ctx,
              title: subtitle.label,
              detail: 'Jellyfin 字幕文件',
              icon: Icons.closed_caption_rounded,
              selected: false, onTap: () async {
            Navigator.pop(ctx);
            await onExternal(subtitle);
          }),
      ],
    ]);

Widget _subtitleTrackTile(
    BuildContext ctx,
    SubtitleTrack track,
    int number,
    String selectedId,
    PlaybackPlan? metadataPlan,
    Future<void> Function(SubtitleTrack) onSelect) {
  final metadata = metadataPlan?.matchTrack('Subtitle',
      title: track.title, language: track.language, codec: track.codec);
  final name = trackName(
      title: metadata?.displayTitle ?? track.title ?? metadata?.title,
      language: track.language ?? metadata?.language,
      fallback: '未标注语言');
  final details = [
    if ((track.codec ?? metadata?.codec)?.isNotEmpty == true)
      (track.codec ?? metadata!.codec!).toUpperCase(),
    if (track.isDefault == true || metadata?.isDefault == true) '默认',
    if (metadata?.isForced == true) '强制字幕',
  ].join(' · ');
  return _trackOption(ctx,
      title: name,
      detail: details,
      index: number,
      icon: Icons.subtitles_rounded,
      selected: selectedId == track.id, onTap: () async {
    await onSelect(track);
    if (ctx.mounted) Navigator.pop(ctx);
  });
}

Widget buildPlaybackOutputPanel(
  BuildContext ctx, {
  required List<AudioDevice> devices,
  required String selected,
}) =>
    _trackSheet(ctx,
        title: '音频输出设备',
        subtitle: '仅当前播放窗口 · 切换时声音可能短暂停顿',
        children: [
          for (final device in videoAudioDeviceOptions(devices))
            _trackOption(ctx,
                title: videoAudioDeviceLabel(device),
                detail: device.name == 'auto' ? '跟随系统的默认输出' : '',
                icon: device.name == 'auto'
                    ? Icons.speaker_rounded
                    : Icons.surround_sound_rounded,
                selected: selected == device.name,
                onTap: () => Navigator.pop(ctx, device)),
        ]);

Widget buildPlaybackChapterPanel(
  BuildContext ctx, {
  required Future<List<VideoChapter>> chapters,
  required Duration position,
  required String Function(Duration) format,
}) =>
    FutureBuilder<List<VideoChapter>>(
      future: chapters,
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <VideoChapter>[];
        final selected = items.lastIndexWhere((item) => item.start <= position);
        return _trackSheet(ctx, title: '章节', subtitle: '当前片源 · 跳转到章节开头',
            children: [
              if (snapshot.connectionState == ConnectionState.waiting)
                const ListTile(title: Text('正在读取章节…'))
              else if (items.isEmpty)
                const ListTile(title: Text('当前片源没有可读取的章节')),
              for (var i = 0; i < items.length; i++)
                ListTile(
                  leading: Icon(i == selected
                      ? Icons.play_circle_outline
                      : Icons.bookmark_border),
                  title: Text(items[i].title),
                  trailing: Text(format(items[i].start)),
                  selected: i == selected,
                  onTap: () => Navigator.pop(ctx, items[i].start),
                ),
            ]);
      },
    );

Widget buildSecondarySubtitlePanel(
  BuildContext ctx, {
  required List<SubtitleTrack> tracks,
  required String selectedId,
}) =>
    _trackSheet(ctx, title: '第二字幕', subtitle: '仅当前片源 · 不替换主字幕', children: [
      ListTile(
        title: const Text('关闭第二字幕'),
        selected: selectedId == 'no',
        onTap: () => Navigator.pop(ctx, 'no'),
      ),
      if (tracks.isEmpty)
        const ListTile(title: Text('没有可用的其他文本字幕轨道')),
      for (final track in tracks)
        ListTile(
          title: Text(trackName(title: track.title, language: track.language,
            fallback: '字幕轨道 ${track.id}')),
          subtitle: Text('轨道 ${track.id}'),
          selected: selectedId == track.id,
          onTap: () => Navigator.pop(ctx, track.id),
        ),
    ]);

Widget buildPlaybackSettingsPanel(
  BuildContext ctx, {
  required bool hasMultipleSources,
  bool showPictureSettings = false,
  bool showPcmRecovery = false,
  bool showAudioDiagnostic = false,
  bool showAudioTiming = false,
  bool showChapters = false,
  bool showSecondarySubtitle = false,
}) =>
    _trackSheet(ctx, title: '播放设置', subtitle: '画质、字幕及其他选项', children: [
      if (showSecondarySubtitle)
        ListTile(
          leading: const Icon(Icons.subtitles_outlined),
          title: const Text('第二字幕'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(ctx, 'secondary-subtitle'),
        ),
      if (showChapters)
        ListTile(
          leading: const Icon(Icons.bookmarks_outlined),
          title: const Text('章节'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(ctx, 'chapters'),
        ),
      if (showPictureSettings)
        ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('画质中心'),
            subtitle: const Text('色调映射、放大与渐变'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.pop(ctx, 'picture-center')),
      if (showPcmRecovery)
        ListTile(
          leading: const Icon(Icons.hearing_rounded),
          title: const Text('恢复默认 PCM 输出'),
          subtitle: const Text('仅当前视频 · 切回系统默认设备并关闭直通和独占'),
          onTap: () => Navigator.pop(ctx, 'pcm-recovery'),
        ),
      if (showAudioDiagnostic)
        ListTile(
          leading: const Icon(Icons.copy_rounded),
          title: const Text('复制音频诊断'),
          subtitle: const Text('仅复制到剪贴板 · 不含片名、服务器或设备标识'),
          onTap: () => Navigator.pop(ctx, 'audio-diagnostic'),
        ),
      if (showAudioTiming)
        ListTile(
          leading: const Icon(Icons.sync_alt_rounded),
          title: const Text('音画同步'),
          subtitle: const Text('仅当前视频 · 提前或延后声音'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(ctx, 'audio-timing'),
        ),
      if (hasMultipleSources)
        ListTile(
            title: const Text('媒体源'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.pop(ctx, 'source')),
    ]);

Widget buildPlaybackSpeedPanel(BuildContext ctx, double currentRate) =>
    _trackSheet(ctx, title: '播放速度', subtitle: '选择本次播放的速度', children: [
      for (final rate in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
        _trackOption(ctx,
          title: rate == 1 ? '正常速度' : '$rate×',
          detail: '',
          icon: Icons.speed_rounded,
          selected: currentRate == rate,
          onTap: () => Navigator.pop(ctx, rate)),
    ]);

enum PlaybackOutputChoice {
  decoder('解码方式', Icons.memory_rounded),
  channels('声道输出', Icons.surround_sound_rounded),
  device('音频输出设备', Icons.speaker_rounded);

  const PlaybackOutputChoice(this.label, this.icon);
  final String label;
  final IconData icon;
}

Widget buildPlaybackOutputMenu(BuildContext ctx) =>
    _trackSheet(ctx, title: '播放输出', subtitle: '解码、声道和设备', children: [
      for (final choice in PlaybackOutputChoice.values)
        ListTile(
          leading: Icon(choice.icon),
          title: Text(choice.label),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(ctx, choice),
        ),
    ]);

Widget buildPlaybackDecoderPanel(BuildContext ctx, bool hardwareAcceleration) =>
    _trackSheet(ctx, title: '解码方式', subtitle: '选择视频解码方式', children: [
      for (final hardware in [true, false])
        _trackOption(ctx,
          title: hardware ? '自动硬件解码' : '软件解码',
          detail: '',
          icon: Icons.memory_rounded,
          selected: hardwareAcceleration == hardware,
          onTap: () => Navigator.pop(ctx, hardware)),
    ]);

Widget buildPlaybackChannelPanel(BuildContext ctx, bool multichannelAudio) =>
    _trackSheet(ctx, title: '声道输出', subtitle: '选择音频声道模式', children: [
      for (final automatic in [true, false])
        _trackOption(ctx,
          title: automatic ? '按设备自动匹配声道' : '立体声输出',
          detail: '',
          icon: Icons.surround_sound_rounded,
          selected: multichannelAudio == automatic,
          onTap: () => Navigator.pop(ctx, automatic)),
    ]);

Widget buildPlaybackAudioTimingPanel(BuildContext ctx, int current) {
  var selected = current.clamp(-VideoAudioTiming.limit, VideoAudioTiming.limit);
  return StatefulBuilder(builder: (context, update) {
    void nudge(int amount) => update(() {
      selected = (selected + amount)
          .clamp(-VideoAudioTiming.limit, VideoAudioTiming.limit);
    });
    final label = VideoAudioTiming.adjustment(selected);
    return _trackSheet(ctx, title: '音画同步', subtitle: '仅当前视频，不保存为默认值',
        children: [
          ListTile(
            title: Text(label),
            subtitle: const Text('嘴型先动：提前声音。声音先到：延后声音。'),
          ),
          Slider(
            min: -VideoAudioTiming.limit.toDouble(),
            max: VideoAudioTiming.limit.toDouble(),
            divisions: 2 * VideoAudioTiming.limit ~/ VideoAudioTiming.step,
            value: selected.toDouble(),
            label: label,
            onChanged: (value) => update(() => selected = value.round()),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(onPressed: () => nudge(-VideoAudioTiming.step),
                  child: const Text('提前 25 ms')),
              OutlinedButton(onPressed: () => nudge(VideoAudioTiming.step),
                  child: const Text('延后 25 ms')),
              TextButton(onPressed: () => update(() => selected = 0),
                  child: const Text('归零')),
            ],
          ),
          const SizedBox(height: 12),
          Center(child: FilledButton(
              onPressed: () => Navigator.pop(ctx, selected),
              child: const Text('应用'))),
        ]);
  });
}

enum VideoPictureControl {
  diagnostic('复制画质诊断', Icons.copy_rounded),
  preset('画质预设', Icons.auto_awesome_outlined),
  startup('下次播放预设', Icons.bookmark_border_rounded),
  tone('HDR 色调映射', Icons.tonality_rounded),
  gamut('色域映射', Icons.palette_outlined),
  scale('画面放大', Icons.zoom_in_rounded),
  downscale('画面缩小', Icons.zoom_out_rounded),
  chroma('色度重建', Icons.color_lens_outlined),
  deband('去色带', Icons.gradient_rounded),
  dither('输出抖动', Icons.grain_rounded);

  const VideoPictureControl(this.label, this.icon);

  final String label;
  final IconData icon;
}

Widget buildPlaybackPictureCenter(
  BuildContext ctx, {
  required Map<VideoPictureControl, String?> current,
  VideoToneMappingSnapshot? tone,
  VideoPicturePreset? startup,
  bool windows = false,
}) =>
    _trackSheet(ctx, title: '画质中心', subtitle: '本地渲染', children: [
      if (current.values.every((value) => value == null))
        const ListTile(
            title: Text('当前渲染路径不可调'),
            subtitle: Text('画质对比需要 gpu-next 且能读取设置。')),
      _pictureControlTile(
          ctx, VideoPictureControl.preset, current[VideoPictureControl.preset]),
      _pictureControlTile(ctx, VideoPictureControl.startup, switch (startup) {
        null => null,
        VideoPicturePreset.original => '不自动应用',
        _ => '已保存：${startup.label}',
      }),
      _pictureControlTile(ctx, VideoPictureControl.diagnostic, '复制到剪贴板，不含账号或媒体地址'),
      _trackSection(ctx, '色彩与清晰度'),
      if (tone?.path.label case final path?)
        ListTile(title: Text('当前路径：$path')),
      for (final option in [
        VideoPictureControl.tone,
        if (windows) VideoPictureControl.gamut,
        VideoPictureControl.scale,
        VideoPictureControl.chroma,
        VideoPictureControl.downscale,
      ])
        if (option == VideoPictureControl.tone && tone != null)
          _pictureControlTile(ctx, option,
              tone.choices.isEmpty ? null : VideoToneMapping.settingLabel(tone.actual),
              unavailable: tone.unavailableReason)
        else
          _pictureControlTile(ctx, option, current[option]),
      _trackSection(ctx, '渐变处理'),
      for (final option in [
        VideoPictureControl.deband,
        VideoPictureControl.dither,
      ])
        _pictureControlTile(ctx, option, current[option]),
    ]);

Widget _pictureControlTile(
  BuildContext ctx,
  VideoPictureControl option,
  String? current, {
  String unavailable = '当前不可调',
}) =>
    ListTile(
      leading: Icon(option.icon),
      title: Text(option.label),
      subtitle: Text(current ?? unavailable),
      enabled: current != null,
      trailing: current == null ? null : const Icon(Icons.chevron_right),
      onTap: current == null ? null : () => Navigator.pop(ctx, option),
    );

Widget buildPlaybackPicturePresets(
  BuildContext ctx, {
  bool windows = false,
  VideoPicturePreset? active,
}) =>
    _trackSheet(ctx, title: '画质预设', subtitle: '只影响本次播放', children: [
      ListTile(
        title: Text(windows ? '同时调整六项画质设置' : '同时调整放大、色度重建和去色带'),
        subtitle: Text(windows
            ? '包含放大、缩小、色度重建、去色带、输出抖动和色域映射，不更改 HDR 色调映射。'
            : '保留当前 HDR 色调映射和输出抖动。各档用于比较，不代表画质评级。'),
      ),
      for (final preset in VideoPicturePreset.values)
        _trackOption(ctx,
            title: preset.label,
            detail: preset.description(windows: windows),
            icon: Icons.tune_rounded,
            selected: preset == active,
            onTap: () => Navigator.pop(ctx, preset)),
    ]);

Widget buildPlaybackStartupPicturePreset(
  BuildContext ctx, {
  required VideoPicturePreset saved,
  bool windows = false,
}) =>
    _trackSheet(ctx, title: '下次播放预设', subtitle: '仅在本机保存', children: [
      const ListTile(
        title: Text('选择后保存，不改变当前画面'),
        subtitle: Text('下次打开新的播放窗口时，仅在支持的 gpu-next 渲染路径应用。'),
      ),
      for (final preset in VideoPicturePreset.values)
        _trackOption(ctx,
            title: preset == VideoPicturePreset.original ? '不自动应用' : preset.label,
            detail: preset == VideoPicturePreset.original
                ? '清除已保存的预设，下次使用播放器原始设置'
                : preset.description(windows: windows),
            icon: Icons.bookmark_border_rounded,
            selected: saved == preset,
            onTap: () => Navigator.pop(ctx, preset)),
    ]);

Widget buildPlaybackPicturePanel(
  BuildContext ctx, {
  required VideoToneMappingSnapshot tone,
}) =>
    _trackSheet(ctx, title: 'HDR 画质', subtitle: '色调映射 · 本次播放', children: [
      if (tone.path.label case final path?)
        ListTile(title: Text('当前路径：$path')),
      if (tone.choices.isEmpty)
        ListTile(title: Text(tone.unavailableReason))
      else ...[
        const ListTile(
            title: Text('仅影响播放器本地映射'),
            subtitle: Text('不改变直放、服务器转码或系统 HDR 开关。画面无需映射时，切换算法可能没有可见差异。')),
        for (final option in tone.choices)
          _trackOption(ctx,
              title: option.label,
              detail: option.description,
              icon: Icons.tonality_rounded,
              selected: tone.selected(option),
              onTap: () => Navigator.pop(ctx, (choice: option, path: tone.path))),
      ],
    ]);

Widget buildPlaybackGamutMappingPanel(
  BuildContext ctx, {
  required String? current,
}) =>
    _trackSheet(ctx, title: '色域映射', subtitle: 'Gamut Mapping · 本次播放', children: [
      if (current == null)
        const ListTile(title: Text('当前渲染路径不支持手动切换色域映射'))
      else ...[
        ListTile(
          title: Text('当前设置：${VideoGamutMapping.settingLabel(current)}'),
          subtitle: const Text('控制超出目标色域的颜色如何处理，不改变 HDR 色调映射、系统 HDR 或显示器色域。'),
        ),
        for (final option in VideoGamutMapping.values)
          _trackOption(ctx,
              title: option.label,
              detail: option.description,
              icon: Icons.palette_outlined,
              selected: option.mpvValue == current,
              onTap: () => Navigator.pop(ctx, option)),
      ],
    ]);

Widget buildPlaybackDownscalingPanel(
  BuildContext ctx, {
  required String original,
  required String current,
  required VideoDownscaling lastChoice,
}) =>
    _trackSheet(ctx, title: '画面缩小', subtitle: '仅本次播放', children: [
      const ListTile(
        title: Text('只调整缩小算法'),
        subtitle: Text('当视频画面区域小于送入渲染器的画面时对比。不会更改屏幕分辨率。'),
      ),
      for (final choice in VideoDownscaling.values)
        _trackOption(ctx,
            title: choice.label,
            detail: choice.description,
            icon: Icons.zoom_out_rounded,
            selected: choice == VideoDownscaling.selected(original, current, lastChoice),
            onTap: () => Navigator.pop(ctx, choice)),
    ]);

Widget buildPlaybackUpscalingPanel(
  BuildContext ctx, {
  required String? original,
  required String? current,
}) =>
    _trackSheet(ctx, title: '画面放大', subtitle: '放大算法 · 本次播放', children: [
      if (original == null || current == null)
        const ListTile(title: Text('当前渲染路径不支持手动切换放大算法'))
      else ...[
        ListTile(
            title: Text('当前设置：$current'),
            subtitle: const Text('画面实际被放大时才适合比较。不会改变屏幕分辨率或片源码率。')),
        for (final option in VideoUpscaling.values)
          _trackOption(ctx,
              title: option.label,
              detail: option.description,
              icon: Icons.zoom_in_rounded,
              selected: option == VideoUpscaling.selected(original, current),
              onTap: () async => Navigator.pop(ctx, option)),
      ],
    ]);

Widget buildPlaybackDebandingPanel(
  BuildContext ctx, {
  required VideoDebanding? current,
}) =>
    _trackSheet(ctx, title: '去色带', subtitle: '平滑渐变断层 · 本次播放', children: [
      if (current == null)
        const ListTile(title: Text('当前渲染路径不支持手动切换去色带'))
      else
        for (final option in VideoDebanding.values)
          _trackOption(ctx,
              title: option.label,
              detail: option.description,
              icon: Icons.gradient_rounded,
              selected: option == current,
              onTap: () async => Navigator.pop(ctx, option)),
    ]);

Widget buildPlaybackDitheringPanel(
  BuildContext ctx, {
  required String? original,
  required String? current,
  VideoDithering lastChoice = VideoDithering.original,
}) =>
    _trackSheet(ctx, title: '输出抖动', subtitle: '颜色量化 · 本次播放', children: [
      if (original == null || current == null)
        const ListTile(title: Text('当前渲染路径不支持手动切换输出抖动'))
      else ...[
        ListTile(
            title: Text('当前设置：${VideoDithering.settingLabel(current)}'),
            subtitle: const Text('只调整播放器本地抖动，不更改系统或显示器输出位深。')),
        for (final option in VideoDithering.values)
          _trackOption(ctx,
              title: option.label,
              detail: option.description,
              icon: Icons.grain_rounded,
              selected: option ==
                  VideoDithering.selected(original, current, lastChoice),
              onTap: () async => Navigator.pop(ctx, option)),
      ],
    ]);

Widget buildPlaybackChromaPanel(
  BuildContext ctx, {
  required String? original,
  required String? current,
  VideoChromaScaling lastChoice = VideoChromaScaling.original,
  bool windows = false,
}) =>
    _trackSheet(ctx, title: '色度重建', subtitle: '彩色边缘 · 本次播放', children: [
      if (original == null || current == null)
        const ListTile(title: Text('当前渲染路径不支持手动切换色度重建'))
      else ...[
        ListTile(
            title: Text('当前设置：${VideoChromaScaling.settingLabel(current)}'),
            subtitle: const Text('对 4:2:0 等色度子采样源生效，不改变画面放大设置。')),
        for (final option in VideoChromaScaling.choices(windows: windows))
          _trackOption(ctx,
              title: option.label,
              detail: option.description,
              icon: Icons.color_lens_outlined,
              selected: option ==
                  VideoChromaScaling.selected(original, current, lastChoice),
              onTap: () async => Navigator.pop(ctx, option)),
      ],
    ]);

Widget buildPlaybackSourcePanel(
  BuildContext ctx, {
  required List<PlaybackPlan> sources,
  required String? selectedSourceId,
}) =>
    _trackSheet(ctx, title: '切换媒体源', subtitle: '选择当前播放的片源', children: [
      for (final option in sources)
        _trackOption(ctx,
          title: option.displayName,
          detail: option.videoDelivery(serverPath: option.transcodeFirst).label,
          icon: Icons.video_file_outlined,
          selected: option.mediaSourceId == selectedSourceId,
          onTap: () => Navigator.pop(ctx, option)),
    ]);

Widget buildPlaybackQueuePanel(
  BuildContext ctx, {
  required List<JellyfinItem> items,
  required int currentIndex,
}) =>
    _trackSheet(ctx, title: '当前专辑播放队列', subtitle: '选择要播放的曲目', children: [
      for (var i = 0; i < items.length; i++)
        _trackOption(ctx,
          title: items[i].name,
          detail: '',
          icon: Icons.music_note_rounded,
          index: i + 1,
          selected: i == currentIndex,
          onTap: () => Navigator.pop(ctx, i)),
    ]);

Widget _trackSheet(BuildContext ctx, {
  required String title,
  required String subtitle,
  required List<Widget> children,
}) {
  final palette = CinemaGlassPalette.of(ctx);
  return Column(mainAxisSize: MainAxisSize.min, children: [
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 9),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(
              fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(subtitle, style: TextStyle(color: palette.muted, fontSize: 12)),
          ]),
        ),
        IconButton(
          tooltip: '关闭',
          onPressed: () => Navigator.pop(ctx),
          icon: const Icon(Icons.close_rounded, size: 20),
        ),
      ]),
    ),
    Divider(height: 1, color: palette.edge),
    Flexible(
      child: ListTileTheme.merge(
        dense: true,
        minVerticalPadding: 6,
        horizontalTitleGap: 10,
        child: ListView(
          shrinkWrap: true,
          primary: false,
          padding: const EdgeInsets.fromLTRB(7, 6, 7, 9),
          children: children,
        ),
      ),
    ),
  ]);
}

Widget _trackSection(BuildContext ctx, String label) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 15, 12, 7),
      child: Text(label,
          style: TextStyle(
              color: CinemaGlassPalette.of(ctx).muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1)),
    );

Widget _trackEmpty(BuildContext ctx, String message) {
  final muted = CinemaGlassPalette.of(ctx).muted;
  return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 22),
      child: Row(children: [
        Icon(Icons.info_outline_rounded, color: muted, size: 18),
        const SizedBox(width: 10),
        Expanded(
            child: Text(message,
                style: TextStyle(color: muted, fontSize: 13))),
      ]),
    );
}

Widget _trackOption(BuildContext ctx,
        {required String title,
        required String detail,
        required IconData icon,
        required bool selected,
        required VoidCallback onTap,
        int? index}) {
    final palette = CinemaGlassPalette.of(ctx);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
      child: Material(
        color: selected
            ? palette.accent.withValues(alpha: .13)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 49),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: selected
                      ? palette.accent.withValues(alpha: .65)
                      : palette.edge),
            ),
            child: Row(children: [
              Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                      color: palette.selection,
                      borderRadius: BorderRadius.circular(11)),
                  child: Center(
                      child: index == null
                          ? Icon(icon,
                              color: selected ? palette.accent : palette.muted,
                              size: 19)
                          : Text('$index',
                              style: TextStyle(
                                  color: palette.muted,
                                  fontWeight: FontWeight.w700)))),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w600)),
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(color: palette.muted, fontSize: 11.5)),
                    ],
                  ])),
              const SizedBox(width: 8),
              Icon(
                  selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                  size: 19,
                  color: selected ? palette.accent : palette.muted),
            ]),
          ),
        ),
      ),
    );
}

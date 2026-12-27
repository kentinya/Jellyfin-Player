import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/video_chroma_scaling.dart';
import 'package:jellyfin_universal_player/video_debanding.dart';
import 'package:jellyfin_universal_player/video_dithering.dart';
import 'package:jellyfin_universal_player/video_downscaling.dart';
import 'package:jellyfin_universal_player/video_gamut_mapping.dart';
import 'package:jellyfin_universal_player/video_picture_preset.dart';
import 'package:jellyfin_universal_player/video_playback_panels.dart';
import 'package:jellyfin_universal_player/video_tone_mapping.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_path.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_session.dart';
import 'package:jellyfin_universal_player/video_upscaling.dart';
import 'package:media_kit/media_kit.dart';

Future<void> _open<T>(
  WidgetTester tester,
  WidgetBuilder panel,
  void Function(T?) onClose,
) async {
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Builder(
    builder: (context) => TextButton(
      onPressed: () async {
        onClose(await showDialog<T>(
          context: context,
          builder: (ctx) => Dialog(
            child: SizedBox(width: 500, height: 480, child: panel(ctx)),
          ),
        ));
      },
      child: const Text('打开面板'),
    ),
  ))));
  await tester.tap(find.text('打开面板'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('audio picker keeps auto available and hides raw endpoint IDs',
      (tester) async {
    AudioDevice? choice;
    const headphones = AudioDevice('wasapi/headset-id', '耳机');
    await _open<AudioDevice>(
        tester,
        (ctx) => buildPlaybackOutputPanel(ctx,
            devices: [AudioDevice.auto(), headphones, headphones],
            selected: 'auto'),
        (result) => choice = result);
    expect(find.text('系统默认设备'), findsOneWidget);
    expect(find.text('耳机'), findsOneWidget);
    expect(find.textContaining('headset-id'), findsNothing);
    await tester.tap(find.text('耳机'));
    await tester.pumpAndSettle();
    expect(choice, headphones);
  });

  testWidgets('picture presets expose four named choices', (tester) async {
    VideoPicturePreset? chosen;
    await _open<VideoPicturePreset>(
        tester,
        (ctx) => buildPlaybackPicturePresets(ctx,
            windows: true, active: VideoPicturePreset.balanced),
        (value) => chosen = value);
    expect(find.text('同时调整六项画质设置'), findsOneWidget);
    expect(find.text('轻量'), findsOneWidget);
    expect(find.text('均衡'), findsOneWidget);
    expect(
        find.descendant(
            of: find.ancestor(
                of: find.text('均衡'), matching: find.byType(InkWell)),
            matching: find.byIcon(Icons.check_circle_rounded)),
        findsOneWidget);
    await tester.tap(find.text('细节'));
    await tester.pumpAndSettle();
    expect(chosen, VideoPicturePreset.detail);
  });

  testWidgets('saved preset is a separate choice for next playback',
      (tester) async {
    VideoPictureControl? opened;
    await _open<VideoPictureControl>(
        tester,
        (ctx) => buildPlaybackPictureCenter(ctx,
            current: const {}, startup: VideoPicturePreset.detail),
        (option) => opened = option);
    // Keep the opt-out reachable even if the active renderer cannot apply it.
    expect(find.text('已保存：细节'), findsOneWidget);
    await tester.tap(find.text('下次播放预设'));
    await tester.pumpAndSettle();
    expect(opened, VideoPictureControl.startup);
  });

  testWidgets('startup preset picker can clear a saved choice', (tester) async {
    VideoPicturePreset? chosen;
    await _open<VideoPicturePreset>(
        tester,
        (ctx) => buildPlaybackStartupPicturePreset(ctx,
            saved: VideoPicturePreset.detail),
        (value) => chosen = value);
    expect(find.text('选择后保存，不改变当前画面'), findsOneWidget);
    await tester.tap(find.text('不自动应用'));
    await tester.pumpAndSettle();
    expect(chosen, VideoPicturePreset.original);
  });

  testWidgets('picture diagnostics can be requested without renderer readback',
      (tester) async {
    VideoPictureControl? opened;
    await _open<VideoPictureControl>(
        tester,
        (ctx) => buildPlaybackPictureCenter(ctx, current: const {}),
        (option) => opened = option);
    await tester.tap(find.text('复制画质诊断'));
    await tester.pumpAndSettle();
    expect(opened, VideoPictureControl.diagnostic);
  });

  testWidgets('picture center shows runtime summaries and opens a control',
      (tester) async {
    VideoPictureControl? opened;
    await _open<VideoPictureControl>(
        tester,
        (ctx) => buildPlaybackPictureCenter(ctx, current: const {
              VideoPictureControl.tone: '自动（默认）',
              VideoPictureControl.scale: 'lanczos',
              VideoPictureControl.chroma: '跟随画面放大',
              VideoPictureControl.deband: '关闭',
              VideoPictureControl.dither: '自动',
            }),
        (option) => opened = option);
    expect(find.text('lanczos'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('跟随画面放大'), 120);
    expect(find.text('跟随画面放大'), findsOneWidget);
    await tester.tap(find.text('色度重建'));
    await tester.pumpAndSettle();
    expect(opened, VideoPictureControl.chroma);
  });

  testWidgets('picture center exposes no selectable options without readback',
      (tester) async {
    await _open<VideoPictureControl>(tester,
        (ctx) => buildPlaybackPictureCenter(ctx, current: const {}), (_) {});
    expect(find.text('当前渲染路径不可调'), findsOneWidget);
    final row = find.ancestor(
        of: find.text('HDR 色调映射'), matching: find.byType(ListTile));
    expect(tester.widget<ListTile>(row).enabled, isFalse);
  });

  test('downscaling restore preserves the baseline and explicit selection', () {
    expect(VideoDownscaling.original.resolve('custom'), 'custom');
    expect(
        VideoDownscaling.selected(
            'hermite', 'hermite', VideoDownscaling.hermite),
        VideoDownscaling.hermite);
    expect(
        VideoDownscaling.selected(
            'hermite', 'mitchell', VideoDownscaling.original),
        VideoDownscaling.mitchell);
  });

  testWidgets('downscaling opens an independent, typed choice', (tester) async {
    VideoDownscaling? chosen;
    await _open<VideoDownscaling>(
        tester,
        (ctx) => buildPlaybackDownscalingPanel(ctx,
            original: 'hermite',
            current: 'hermite',
            lastChoice: VideoDownscaling.original),
        (value) => chosen = value);
    await tester.tap(find.text('Mitchell'));
    await tester.pumpAndSettle();
    expect(chosen, VideoDownscaling.mitchell);
  });

  test('chroma restore retains inheritance and distinguishes unavailable', () {
    expect(VideoChromaScaling.original.resolve(''), '');
    expect(VideoChromaScaling.settingLabel(''), '跟随画面放大');
    expect(VideoChromaScaling.settingLabel(null), isNull);
    expect(
      VideoChromaScaling.selected(
          'bilinear', 'bilinear', VideoChromaScaling.bilinear),
      VideoChromaScaling.bilinear,
    );
  });

  testWidgets('chroma inherits the luma filter until explicitly selected',
      (tester) async {
    VideoChromaScaling? choice;
    await _open<VideoChromaScaling>(
        tester,
        (ctx) => buildPlaybackChromaPanel(ctx, original: '', current: ''),
        (value) => choice = value);
    expect(find.text('当前设置：跟随画面放大'), findsOneWidget);
    await tester.tap(find.text('EWA Lanczos'));
    await tester.pumpAndSettle();
    expect(choice, VideoChromaScaling.ewaLanczos);
  });

  testWidgets('missing chroma support does not offer filter settings',
      (tester) async {
    await _open<VideoChromaScaling>(
        tester,
        (ctx) => buildPlaybackChromaPanel(ctx, original: null, current: null),
        (_) {});
    expect(find.text('当前渲染路径不支持手动切换色度重建'), findsOneWidget);
    expect(find.text('EWA Lanczos'), findsNothing);
  });

  test('explicit automatic and restore can share an engine value', () {
    expect(VideoDithering.selected('auto', 'auto', VideoDithering.automatic),
        VideoDithering.automatic);
    expect(VideoDithering.selected('auto', 'auto', VideoDithering.original),
        VideoDithering.original);
    expect(VideoDithering.selected('auto', 'no', VideoDithering.automatic),
        VideoDithering.off);
  });

  testWidgets('explicit automatic is checked even when default is auto',
      (tester) async {
    await _open<VideoDithering>(
        tester,
        (ctx) => buildPlaybackDitheringPanel(ctx,
            original: 'auto',
            current: 'auto',
            lastChoice: VideoDithering.automatic),
        (_) {});
    Finder checkFor(String label) => find.descendant(
          of: find.ancestor(
              of: find.text(label), matching: find.byType(InkWell)),
          matching: find.byIcon(Icons.check_circle_rounded),
        );
    expect(checkFor('自动抖动'), findsOneWidget);
    expect(checkFor('默认（还原）'), findsNothing);
  });

  test('dither readback distinguishes automatic, off, fixed and unavailable',
      () {
    expect(VideoDithering.normalize('0'), 'auto');
    expect(VideoDithering.normalize('-1'), 'no');
    expect(VideoDithering.settingLabel('10'), '固定目标 10 bit');
    expect(VideoDithering.settingLabel('n/a'), isNull);
    expect(VideoDithering.original.resolve('10'), '10');
  });

  testWidgets('dither panel returns a choice without assuming display depth',
      (tester) async {
    VideoDithering? choice;
    await _open<VideoDithering>(
        tester,
        (ctx) =>
            buildPlaybackDitheringPanel(ctx, original: 'auto', current: 'auto'),
        (value) => choice = value);
    expect(find.text('当前设置：自动'), findsOneWidget);
    await tester.tap(find.text('关闭抖动'));
    await tester.pumpAndSettle();
    expect(choice, VideoDithering.off);
  });

  testWidgets('dither controls are absent without renderer readback',
      (tester) async {
    await _open<VideoDithering>(
        tester,
        (ctx) =>
            buildPlaybackDitheringPanel(ctx, original: null, current: null),
        (_) {});
    expect(find.text('当前渲染路径不支持手动切换输出抖动'), findsOneWidget);
    expect(find.text('关闭抖动'), findsNothing);
  });

  test('unavailable debanding readback is not the same as off', () {
    expect(VideoDebanding.fromEngine('yes'), VideoDebanding.on);
    expect(VideoDebanding.fromEngine('no'), VideoDebanding.off);
    expect(VideoDebanding.fromEngine('n/a'), isNull);
    expect(VideoDebanding.fromEngine(null), isNull);
  });

  testWidgets('debanding panel returns only the requested choice',
      (tester) async {
    VideoDebanding? choice;
    await _open<VideoDebanding>(
        tester,
        (ctx) => buildPlaybackDebandingPanel(ctx, current: VideoDebanding.off),
        (value) => choice = value);
    await tester.tap(find.text('开启去色带'));
    await tester.pumpAndSettle();
    expect(choice, VideoDebanding.on);
  });

  testWidgets('unsupported debanding path cannot change the filter',
      (tester) async {
    await _open<VideoDebanding>(tester,
        (ctx) => buildPlaybackDebandingPanel(ctx, current: null), (_) {});
    expect(find.text('当前渲染路径不支持手动切换去色带'), findsOneWidget);
    expect(find.text('开启去色带'), findsNothing);
  });

  test('upscaler restore retains the actual initial filter', () {
    expect(VideoUpscaling.original.resolve('mitchell'), 'mitchell');
    expect(VideoUpscaling.ewaLanczos.resolve('mitchell'), 'ewa_lanczos');
    expect(
        VideoUpscaling.selected('lanczos', 'lanczos'), VideoUpscaling.original);
    expect(
        VideoUpscaling.selected('mitchell', 'lanczos'), VideoUpscaling.lanczos);
    expect(VideoUpscaling.selected('mitchell', 'unlisted'), isNull);
  });

  testWidgets('upscaling panel returns the requested filter', (tester) async {
    VideoUpscaling? choice;
    await _open<VideoUpscaling>(
        tester,
        (ctx) => buildPlaybackUpscalingPanel(ctx,
            original: 'lanczos', current: 'lanczos'),
        (value) => choice = value);
    expect(find.text('当前设置：lanczos'), findsOneWidget);
    await tester.tap(find.text('EWA Lanczos'));
    await tester.pumpAndSettle();
    expect(choice, VideoUpscaling.ewaLanczos);
  });

  testWidgets('upscaling panel hides options when readback is unavailable',
      (tester) async {
    await _open<VideoUpscaling>(
        tester,
        (ctx) =>
            buildPlaybackUpscalingPanel(ctx, original: null, current: null),
        (_) {});
    expect(find.text('当前渲染路径不支持手动切换放大算法'), findsOneWidget);
    expect(find.text('EWA Lanczos'), findsNothing);
  });

  testWidgets('picture panel returns a typed HDR10+ tone mapping option',
      (tester) async {
    const path = (
      input: VideoRenderTransfer.pq,
      target: VideoRenderTransfer.pq,
      gpuNext: true,
      dolby: false,
      compatibleBase: false,
      hdr10Plus: true,
      hdr10Input: true,
      hdr10Target: true,
    );
    VideoToneMappingSelection? choice;
    await _open<VideoToneMappingSelection>(
        tester,
        (ctx) => buildPlaybackPicturePanel(ctx,
            tone: const VideoToneMappingSnapshot(path, 'auto', 'auto')),
        (value) => choice = value);
    await tester.scrollUntilVisible(find.text('ST 2094-40'), 100);
    await tester.tap(find.text('ST 2094-40'));
    await tester.pumpAndSettle();
    expect(choice, (choice: VideoToneMapping.st2094_40, path: path));
  });

  testWidgets('Windows chroma panel offers Mitchell as a distinct choice',
      (tester) async {
    VideoChromaScaling? choice;
    await _open<VideoChromaScaling>(
        tester,
        (ctx) => buildPlaybackChromaPanel(ctx,
            original: '', current: '', windows: true),
        (value) => choice = value);
    await tester.tap(find.text('Mitchell'));
    await tester.pumpAndSettle();
    expect(choice, VideoChromaScaling.mitchell);
    expect(choice?.mpvValue, 'mitchell');
  });

  testWidgets('Windows picture center opens the independent gamut control',
      (tester) async {
    VideoPictureControl? opened;
    await _open<VideoPictureControl>(
        tester,
        (ctx) => buildPlaybackPictureCenter(ctx, windows: true, current: const {
              VideoPictureControl.tone: 'BT.2446A',
              VideoPictureControl.gamut: '感知映射',
            }),
        (option) => opened = option);
    await tester.scrollUntilVisible(find.text('感知映射'), 100);
    await tester.tap(find.text('色域映射'));
    await tester.pumpAndSettle();
    expect(opened, VideoPictureControl.gamut);
  });

  testWidgets('Windows gamut control is disabled without a runtime readback',
      (tester) async {
    await _open<VideoPictureControl>(
        tester,
        (ctx) => buildPlaybackPictureCenter(ctx, windows: true, current: const {
              VideoPictureControl.tone: 'BT.2446A',
            }),
        (_) {});
    await tester.scrollUntilVisible(find.text('色域映射'), 100);
    final row =
        find.ancestor(of: find.text('色域映射'), matching: find.byType(ListTile));
    expect(tester.widget<ListTile>(row).enabled, isFalse);
  });

  testWidgets('gamut panel returns a typed strategy', (tester) async {
    VideoGamutMapping? chosen;
    await _open<VideoGamutMapping>(
        tester,
        (ctx) => buildPlaybackGamutMappingPanel(ctx, current: 'auto'),
        (value) => chosen = value);
    await tester.tap(find.text('感知映射'));
    await tester.pumpAndSettle();
    expect(chosen, VideoGamutMapping.perceptual);
    expect(chosen?.mpvValue, 'perceptual');
    expect(VideoGamutMapping.original.resolve('absolute'), 'absolute');
  });

  testWidgets('unsupported picture path does not offer switches',
      (tester) async {
    await _open<VideoToneMappingSelection>(
        tester,
        (ctx) => buildPlaybackPicturePanel(ctx,
            tone: const VideoToneMappingSnapshot(
                videoToneMappingUnavailable, null, null)),
        (_) {});
    expect(find.text(videoToneMappingUnavailable.unavailableReason),
        findsOneWidget);
    expect(find.text('BT.2390'), findsNothing);
  });

  testWidgets('choosing an episode returns that item and its resume position',
      (tester) async {
    final api = JellyfinApi()..setServer('https://example.test');
    addTearDown(api.dispose);
    final episode = JellyfinItem.fromJson({
      'Id': 'e2',
      'Name': '第二集测试',
      'Type': 'Episode',
      'SeriesId': 'series',
      'ParentIndexNumber': 1,
      'IndexNumber': 2,
      'UserData': {'PlaybackPositionTicks': 650000000},
    });
    JellyfinItem? result;
    await _open<JellyfinItem>(
        tester,
        (ctx) => buildPlaybackEpisodePanel(
              ctx,
              api: api,
              current: episode,
              load: () async => [episode],
            ),
        (value) => result = value);
    await tester.tap(find.textContaining('第二集测试'));
    await tester.pumpAndSettle();
    expect(result, same(episode));
  });

  testWidgets('episode panel opens on the playing episode and its season',
      (tester) async {
    final api = JellyfinApi()..setServer('https://example.test');
    addTearDown(api.dispose);
    // A playback item may not have the season metadata from the series list.
    const current = JellyfinItem(id: 'active', name: '正在看的剧集', type: 'Episode');
    final episodes = [
      for (var season = 1; season < 10; season++)
        JellyfinItem(
            id: 's$season',
            name: '第一集',
            type: 'Episode',
            parentIndexNumber: season,
            indexNumber: 1),
      for (var index = 1; index <= 30; index++)
        JellyfinItem(
            id: index == 28 ? current.id : 's10e$index',
            name: index == 28 ? current.name : '剧集 $index',
            type: 'Episode',
            parentIndexNumber: 10,
            indexNumber: index),
    ];
    JellyfinItem? choice;
    await _open<JellyfinItem>(
        tester,
        (ctx) => buildPlaybackEpisodePanel(ctx,
            api: api, current: current, load: () async => episodes),
        (value) => choice = value);
    final season = find.widgetWithText(ChoiceChip, '第 10 季');
    expect(season.hitTestable(), findsOneWidget);
    expect(tester.widget<ChoiceChip>(season).selected, isTrue);
    expect(find.textContaining(current.name).hitTestable(), findsOneWidget);
    expect(find.text('正在播放').hitTestable(), findsOneWidget);
    expect(choice, isNull);
  });

  testWidgets('audio panel stays open until track selection completes',
      (tester) async {
    final switchDone = Completer<void>();
    final selected = <AudioTrack>[];
    final track = AudioTrack('2', '测试音轨', null);
    await _open<void>(
        tester,
        (ctx) => buildPlaybackAudioPanel(
              ctx,
              available: [track],
              selectedId: 'auto',
              metadataPlan: null,
              onSelect: (value) {
                selected.add(value);
                return switchDone.future;
              },
            ),
        (_) {});
    await tester.tap(find.text('测试音轨'));
    await tester.pumpAndSettle();
    expect(selected.single, same(track));
    expect(find.byType(Dialog), findsOneWidget);
    switchDone.complete();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('external subtitle closes panel before starting download',
      (tester) async {
    final subtitle = ExternalSubtitle(
        label: '外挂字幕测试', uri: Uri.parse('https://example.test/subtitle'));
    final transfer = Completer<void>();
    ExternalSubtitle? selected;
    Route<dynamic>? panelRoute;
    await _open<void>(tester, (ctx) {
      panelRoute = ModalRoute.of(ctx);
      return buildPlaybackSubtitlePanel(
        ctx,
        available: [],
        selectedId: 'no',
        metadataPlan: null,
        externalSubtitles: [subtitle],
        onSelect: (_) async => fail('Not an embedded subtitle'),
        onExternal: (value) {
          expect(panelRoute!.isCurrent, isFalse);
          selected = value;
          return transfer.future;
        },
      );
    }, (_) {});
    await tester.tap(find.text('外挂字幕测试'));
    await tester.pumpAndSettle();
    expect(selected, same(subtitle));
    expect(find.byType(Dialog), findsNothing);
    transfer.complete();
    await tester.pump();
  });

  testWidgets('video settings expose the picture panel entry', (tester) async {
    String? choice;
    await _open<String>(
        tester,
        (ctx) => buildPlaybackSettingsPanel(
              ctx,
              hasMultipleSources: false,
              showPictureSettings: true,
            ),
        (value) => choice = value);
    expect(find.text('画面放大'), findsNothing);
    await tester.tap(find.text('画质中心'));
    await tester.pumpAndSettle();
    expect(choice, 'picture-center');
  });

  testWidgets('copies audio diagnostics only from the advertised menu action',
      (tester) async {
    String? choice;
    await _open<String>(
        tester,
        (ctx) => buildPlaybackSettingsPanel(
              ctx,
              hasMultipleSources: false,
              showAudioDiagnostic: true,
            ),
        (value) => choice = value);
    await tester.tap(find.text('复制音频诊断'));
    await tester.pumpAndSettle();
    expect(choice, 'audio-diagnostic');
  });

  testWidgets('audio timing route applies the signed preview, not a click',
      (tester) async {
    int? selected;
    await _open<int>(tester, (ctx) => buildPlaybackAudioTimingPanel(ctx, 25),
        (value) => selected = value);
    expect(find.text('声音延后 25 ms'), findsOneWidget);
    await tester.tap(find.text('归零'));
    await tester.pump();
    expect(find.text('不调整（0 ms）'), findsOneWidget);
    await tester.tap(find.text('提前 25 ms'));
    await tester.pump();
    expect(find.text('声音提前 25 ms'), findsOneWidget);
    expect(selected, isNull);
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(selected, -25);
  });

  testWidgets('general settings no longer contain speed or output choices',
      (tester) async {
    await _open<String>(
      tester,
      (ctx) => buildPlaybackSettingsPanel(ctx, hasMultipleSources: false),
      (_) {},
    );
    for (final label in [
      '媒体源',
      '复制音频诊断',
      '播放速度',
      '1.25×',
      '自动硬件解码',
      '立体声输出',
      '音频输出设备',
    ]) {
      expect(find.text(label), findsNothing);
    }
  });

  testWidgets('standalone speed chooser returns the requested rate',
      (tester) async {
    double? choice;
    await _open<double>(tester, (ctx) => buildPlaybackSpeedPanel(ctx, 1),
        (value) => choice = value);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    await tester.tap(find.text('1.25×'));
    await tester.pumpAndSettle();
    expect(choice, 1.25);
  });

  testWidgets('output menu routes decoder, channels and device independently',
      (tester) async {
    for (final option in PlaybackOutputChoice.values) {
      PlaybackOutputChoice? choice;
      await _open<PlaybackOutputChoice>(
          tester, buildPlaybackOutputMenu, (value) => choice = value);
      await tester.tap(find.text(option.label));
      await tester.pumpAndSettle();
      expect(choice, option);
    }

    bool? hardware;
    await _open<bool>(tester, (ctx) => buildPlaybackDecoderPanel(ctx, true),
        (value) => hardware = value);
    await tester.tap(find.text('软件解码'));
    await tester.pumpAndSettle();
    expect(hardware, isFalse);

    bool? automatic;
    await _open<bool>(tester, (ctx) => buildPlaybackChannelPanel(ctx, true),
        (value) => automatic = value);
    await tester.tap(find.text('立体声输出'));
    await tester.pumpAndSettle();
    expect(automatic, isFalse);
  });
}

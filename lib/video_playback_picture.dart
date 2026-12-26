part of 'video_playback_page.dart';

// Picture controls are kept separate from entry, recovery and track selection.
extension _PlaybackPictureControls on _PlaybackPageState {
  static const _pictureReadTimeout = Duration(milliseconds: 600);

  Future<bool> _isGpuNextPictureRenderer(NativePlayer engine) async {
    if (!nativeSurface || nativeUnavailable || activeItem.isAudio) return false;
    try {
      final renderer =
          await engine.getProperty('current-vo').timeout(_pictureReadTimeout);
      return renderer.trim() == 'gpu-next';
    } catch (_) {
      return false;
    }
  }

  Future<String?> _readPictureOption(
      NativePlayer engine, VideoPictureOption option) async {
    try {
      final raw = await engine
          .getProperty(option.property)
          .timeout(_pictureReadTimeout);
      final type = option.inheritsScale && raw.trim().isEmpty
          ? await engine
              .getProperty('option-info/${option.mpvName}/type')
              .timeout(_pictureReadTimeout)
          : null;
      return option.normalize(raw, optionType: type);
    } catch (_) {
      return null;
    }
  }

  Future<PicturePresetSettings> _readPictureOptions(
      NativePlayer engine, Iterable<VideoPictureOption> options) async {
    if (!await _isGpuNextPictureRenderer(engine)) return {};
    final values = await Future.wait(options.map((option) async =>
        (option: option, value: await _readPictureOption(engine, option))));
    return {
      for (final entry in values)
        if (entry.value != null) entry.option: entry.value!,
    };
  }

  Future<void> _writePictureOption(
          NativePlayer engine, VideoPictureOption option, String value) =>
      engine
          .setProperty(option.property, value)
          .timeout(const Duration(seconds: 1));

  Future<void> _chooseRenderOption<T>({
    required VideoPictureOption option,
    required Widget Function(BuildContext, String?, String?) panel,
    required String Function(T, String) resolve,
    required void Function(T) onApplied,
    required String failure,
    bool announceUnchanged = false,
    bool hideIfUnavailable = false,
  }) async {
    final engine = player.platform;
    if (engine is! NativePlayer || _changingPictureSettings) return;
    final attempt = _entryAttempt;
    _changingPictureSettings = true;
    try {
      await chooseVideoPictureOption<T, String>(
        isCurrent: () =>
            _currentEntry(attempt) &&
            canControl &&
            nativeSurface &&
            !nativeUnavailable,
        read: () async => await _isGpuNextPictureRenderer(engine)
            ? _readPictureOption(engine, option)
            : null,
        original: _originalPictureOptions[option],
        choose: (baseline, current) async =>
            hideIfUnavailable && current == null
                ? null
                : _sidePanel<T>(
                    Builder(builder: (ctx) => panel(ctx, baseline, current)),
                  ),
        resolve: resolve,
        rememberOriginal: (value) => _originalPictureOptions[option] ??= value,
        write: (value) => _writePictureOption(engine, option, value),
        onApplied: onApplied,
        onFailure: () => _showFeedback(failure),
        announceUnchanged: announceUnchanged,
      );
    } finally {
      _changingPictureSettings = false;
    }
  }

  VideoToneMappingSession? _createToneMapping() {
    final engine = player.platform;
    if (engine is! NativePlayer) return null;
    Future<String> read(String key) =>
        engine.getProperty(key).timeout(_pictureReadTimeout);
    return VideoToneMappingSession(
      readPath: () async =>
          nativeSurface && !nativeUnavailable && !activeItem.isAudio
              ? await readVideoToneMappingPath(read)
              : videoToneMappingUnavailable,
      read: read,
      write: (property, value) => engine
          .setProperty(property, value)
          .timeout(const Duration(seconds: 1)),
    );
  }

  Future<void> _chooseToneMapping() async {
    final session = _toneMapping;
    if (session == null || _changingPictureSettings) return;
    final attempt = _entryAttempt;
    bool current() => _currentEntry(attempt) && canControl;
    _changingPictureSettings = true;
    try {
      final first = await session.snapshot();
      if (!current()) return;
      final updates = session.updates(current: current);
      final selected =
          await _sidePanel<VideoToneMappingSelection>(StreamBuilder(
        stream: updates,
        initialData: first,
        builder: (ctx, state) =>
            buildPlaybackPicturePanel(ctx, tone: state.data!),
      ));
      if (selected == null || !current()) return;
      final applied = await session.select(selected.choice, selected.path,
          current: current);
      if (!current()) return;
      session.watchOverride(current: () => _currentEntry(attempt));
      _showFeedback(applied
          ? '色调映射：${selected.choice.label}'
          : '渲染路径已变化或设置未确认，请重新打开画质中心');
    } finally {
      _changingPictureSettings = false;
    }
  }

  Future<void> _chooseGamutMapping() => _chooseRenderOption<VideoGamutMapping>(
        option: VideoPictureOption.gamut,
        panel: (ctx, _, current) =>
            buildPlaybackGamutMappingPanel(ctx, current: current),
        resolve: (choice, baseline) => choice.resolve(baseline),
        onApplied: (choice) => _showFeedback('色域映射：${choice.label}'),
        failure: '未能确认色域映射切换',
      );

  Future<void> _chooseDownscaling() => _chooseRenderOption<VideoDownscaling>(
        option: VideoPictureOption.downscale,
        panel: (ctx, original, current) => buildPlaybackDownscalingPanel(ctx,
            original: original!,
            current: current!,
            lastChoice: _lastDownscalingChoice),
        resolve: (choice, baseline) => choice.resolve(baseline),
        onApplied: (choice) {
          _lastDownscalingChoice = choice;
          _showFeedback('画面缩小：${choice.label}');
        },
        failure: '未能确认缩小算法切换',
        hideIfUnavailable: true,
        announceUnchanged: true,
      );

  Future<void> _chooseUpscaling() => _chooseRenderOption<VideoUpscaling>(
        option: VideoPictureOption.scale,
        panel: (ctx, original, current) => buildPlaybackUpscalingPanel(ctx,
            original: original, current: current),
        resolve: (choice, baseline) => choice.resolve(baseline),
        onApplied: (choice) => _showFeedback('放大算法：${choice.label}'),
        failure: '未能确认放大算法切换',
      );

  Future<void> _chooseDebanding() => _chooseRenderOption<VideoDebanding>(
        option: VideoPictureOption.deband,
        panel: (ctx, _, current) => buildPlaybackDebandingPanel(ctx,
            current: VideoDebanding.fromEngine(current)),
        resolve: (choice, _) => choice.mpvValue,
        onApplied: (choice) => _showFeedback(choice.label),
        failure: '未能确认去色带切换',
      );

  Future<void> _chooseDithering() => _chooseRenderOption<VideoDithering>(
        option: VideoPictureOption.dither,
        panel: (ctx, original, current) => buildPlaybackDitheringPanel(ctx,
            original: original,
            current: current,
            lastChoice: _lastDitheringChoice),
        resolve: (choice, baseline) => choice.resolve(baseline),
        onApplied: (choice) {
          _lastDitheringChoice = choice;
          _showFeedback('输出抖动：${choice.label}');
        },
        failure: '未能确认输出抖动切换',
        announceUnchanged: true,
      );

  Future<void> _chooseChromaScaling() =>
      _chooseRenderOption<VideoChromaScaling>(
        option: VideoPictureOption.chroma,
        panel: (ctx, original, current) => buildPlaybackChromaPanel(ctx,
            original: original,
            current: current,
            lastChoice: _lastChromaChoice,
            windows: Platform.isWindows),
        resolve: (choice, baseline) => choice.resolve(baseline),
        onApplied: (choice) {
          _lastChromaChoice = choice;
          _showFeedback('色度重建：${choice.label}');
        },
        failure: '未能确认色度重建切换',
        announceUnchanged: true,
      );

  Future<void> _choosePicturePreset(VideoPicturePreset? active) async {
    if (_changingPictureSettings) return;
    final engine = player.platform;
    if (engine is! NativePlayer || !nativeSurface || !canControl) return;
    final attempt = _entryAttempt;
    bool current() =>
        _currentEntry(attempt) &&
        nativeSurface &&
        !nativeUnavailable &&
        canControl;
    final selected = await _sidePanel<VideoPicturePreset>(Builder(
        builder: (ctx) => buildPlaybackPicturePresets(ctx,
            windows: Platform.isWindows, active: active)));
    if (selected == null || !current() || _changingPictureSettings) return;
    await _applyPicturePresetToEngine(engine, selected, current);
  }

  Future<void> _applyStartupPicturePreset(int attempt) async {
    final engine = player.platform;
    if (_loadedStartupPicturePreset ||
        !nativeSurface ||
        engine is! NativePlayer) {
      return;
    }
    _loadedStartupPicturePreset = true;
    bool current() =>
        _currentEntry(attempt) && nativeSurface && !nativeUnavailable;
    final selected = await _readStartupPicturePreset();
    if (selected == null ||
        selected == VideoPicturePreset.original ||
        !current()) {
      return;
    }
    await _applyPicturePresetToEngine(engine, selected, current,
        announce: false);
  }

  Future<VideoPicturePreset?> _readStartupPicturePreset() async {
    try {
      return await _PlaybackPageState._picturePresetStore
          .load()
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {
      return null;
    }
  }

  Future<void> _chooseStartupPicturePreset(VideoPicturePreset saved) async {
    final attempt = _entryAttempt;
    bool current() => mounted && canControl && attempt == _entryAttempt;
    if (!current() || _savingStartupPicturePreset) return;
    final selected = await _sidePanel<VideoPicturePreset>(Builder(
        builder: (ctx) => buildPlaybackStartupPicturePreset(ctx,
            saved: saved, windows: Platform.isWindows)));
    if (selected == null ||
        selected == saved ||
        !current() ||
        _savingStartupPicturePreset) {
      return;
    }
    _savingStartupPicturePreset = true;
    try {
      await _PlaybackPageState._picturePresetStore.save(selected);
      if (!current()) return;
      _showFeedback(selected == VideoPicturePreset.original
          ? '下次播放不自动应用预设'
          : '已保存「${selected.label}」，下次播放时应用');
    } catch (_) {
      if (current()) _showFeedback('保存画质预设失败');
    } finally {
      _savingStartupPicturePreset = false;
    }
  }

  Future<void> _applyPicturePresetToEngine(
    NativePlayer engine,
    VideoPicturePreset selected,
    bool Function() current, {
    bool announce = true,
  }) async {
    _changingPictureSettings = true;
    try {
      if (!current()) return;
      final windows = Platform.isWindows;
      final options = VideoPicturePreset.options(windows: windows);
      final previous = await _readPictureOptions(engine, options);
      if (!current()) return;
      if (!options.every(previous.containsKey)) {
        if (announce) _showFeedback('当前渲染设置读取不完整，未应用预设');
        return;
      }
      for (final setting in previous.entries) {
        _originalPictureOptions.putIfAbsent(setting.key, () => setting.value);
      }
      final target =
          selected.resolve(_originalPictureOptions, windows: windows);
      final outcome = await applyPicturePreset(
        previous: previous,
        target: target,
        isCurrent: current,
        write: (option, value) async {
          await _writePictureOption(engine, option, value);
          return current() && await _readPictureOption(engine, option) == value;
        },
      );
      if (!current()) return;
      switch (outcome) {
        case PicturePresetResult.applied:
          final restoring = selected == VideoPicturePreset.original;
          _lastChromaChoice = restoring
              ? VideoChromaScaling.original
              : VideoChromaScaling.values.firstWhere((choice) =>
                  choice.mpvValue == target[VideoPictureOption.chroma]);
          if (windows) {
            _lastDownscalingChoice = restoring
                ? VideoDownscaling.original
                : VideoDownscaling.values.firstWhere((choice) =>
                    choice.mpvValue == target[VideoPictureOption.downscale]);
            _lastDitheringChoice = restoring
                ? VideoDithering.original
                : VideoDithering.values.firstWhere((choice) =>
                    choice.mpvValue == target[VideoPictureOption.dither]);
          }
          if (announce) _showFeedback('画质预设：${selected.label}');
          break;
        case PicturePresetResult.restored:
          if (announce) _showFeedback('画质预设未应用，已恢复切换前的设置');
        case PicturePresetResult.recoveryUnconfirmed:
          _showFeedback('未能完整恢复，请在画质中心核对当前设置');
        case PicturePresetResult.interrupted:
          break;
      }
    } finally {
      _changingPictureSettings = false;
    }
  }

  Future<void> _copyPictureDiagnostic(
      int attempt, Map<VideoPictureControl, String?> settings) async {
    final engine = player.platform;
    final entries = engine is NativePlayer
        ? await Future.wait([
            'current-vo',
            'video-target-params/gamma',
            'frame-drop-count',
            'decoder-frame-drop-count',
            ...VideoPictureGeometry.properties,
          ].map((key) async {
            try {
              final value = await engine
                  .getProperty(key)
                  .timeout(const Duration(milliseconds: 600));
              return MapEntry(key, value);
            } catch (_) {
              return MapEntry(key, '');
            }
          }))
        : const <MapEntry<String, String>>[];
    if (!_currentEntry(attempt) || !canControl) return;
    final report = formatVideoPictureDiagnostic(
      probe: PlaybackProbe(Map.fromEntries(entries)),
      nativeSurface: nativeSurface,
      tone: settings[VideoPictureControl.tone],
      gamut: settings[VideoPictureControl.gamut],
      scale: settings[VideoPictureControl.scale],
      downscale: settings[VideoPictureControl.downscale],
      chroma: settings[VideoPictureControl.chroma],
      deband: settings[VideoPictureControl.deband],
      dither: settings[VideoPictureControl.dither],
    );
    try {
      await Clipboard.setData(ClipboardData(text: report));
      if (_currentEntry(attempt)) _showFeedback('已复制画质诊断');
    } catch (_) {
      if (_currentEntry(attempt)) _showFeedback('无法复制画质诊断');
    }
  }

  Future<void> _showPictureCenter() async {
    if (!canControl || activeItem.isAudio || _changingPictureSettings) return;
    final attempt = _entryAttempt;
    final engine = player.platform;
    final saved = _readStartupPicturePreset();
    final firstTone = _toneMapping?.snapshot();
    final windows = Platform.isWindows;
    final settings = engine is NativePlayer
        ? await _readPictureOptions(engine, [
            for (final option in VideoPictureOption.values)
              if (windows || option != VideoPictureOption.gamut) option,
          ])
        : const <VideoPictureOption, String>{};
    final matchingPreset = VideoPicturePreset.match(settings, windows: windows);
    final current = {
      VideoPictureControl.tone:
          VideoToneMapping.settingLabel(settings[VideoPictureOption.tone]),
      if (windows)
        VideoPictureControl.gamut:
            VideoGamutMapping.settingLabel(settings[VideoPictureOption.gamut]),
      VideoPictureControl.scale: settings[VideoPictureOption.scale],
      VideoPictureControl.downscale:
          VideoDownscaling.settingLabel(settings[VideoPictureOption.downscale]),
      VideoPictureControl.chroma:
          VideoChromaScaling.settingLabel(settings[VideoPictureOption.chroma]),
      VideoPictureControl.deband: switch (settings[VideoPictureOption.deband]) {
        'yes' => '开启',
        'no' => '关闭',
        _ => null,
      },
      VideoPictureControl.dither:
          VideoDithering.settingLabel(settings[VideoPictureOption.dither]),
      if (VideoPicturePreset.options(windows: windows)
          .every(settings.containsKey))
        VideoPictureControl.preset: matchingPreset == null
            ? '自定义 / 引擎设置'
            : '当前组合：${matchingPreset.label}',
    };
    final startupPreset = await saved;
    final tone = await firstTone ??
        const VideoToneMappingSnapshot(videoToneMappingUnavailable, null, null);
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final updates = _toneMapping?.updates(
        current: () => _currentEntry(attempt) && canControl);
    final option = await _sidePanel<VideoPictureControl>(StreamBuilder(
        stream: updates,
        initialData: tone,
        builder: (ctx, state) => buildPlaybackPictureCenter(ctx,
            current: current,
            tone: state.data!,
            startup: startupPreset,
            windows: windows)));
    if (option == null || !mounted || !canControl || attempt != _entryAttempt) {
      return;
    }
    switch (option) {
      case VideoPictureControl.diagnostic:
        await _copyPictureDiagnostic(attempt, current);
      case VideoPictureControl.preset:
        await _choosePicturePreset(matchingPreset);
      case VideoPictureControl.startup:
        if (startupPreset != null) {
          await _chooseStartupPicturePreset(startupPreset);
        }
      case VideoPictureControl.tone:
        await _chooseToneMapping();
      case VideoPictureControl.gamut:
        if (windows) await _chooseGamutMapping();
      case VideoPictureControl.scale:
        await _chooseUpscaling();
      case VideoPictureControl.downscale:
        await _chooseDownscaling();
      case VideoPictureControl.chroma:
        await _chooseChromaScaling();
      case VideoPictureControl.deband:
        await _chooseDebanding();
      case VideoPictureControl.dither:
        await _chooseDithering();
    }
  }
}

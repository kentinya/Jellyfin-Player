part of 'video_playback_page.dart';

// Picture controls are kept separate from entry, recovery and track selection.
extension _PlaybackPictureControls on _PlaybackPageState {
  Future<VideoToneMapping?> _currentToneMapping(NativePlayer engine) async {
    if (!nativeSurface || activeItem.isAudio) return null;
    try {
      final renderer = await engine
          .getProperty('current-vo')
          .timeout(const Duration(milliseconds: 600));
      final option = await engine
          .getProperty('tone-mapping')
          .timeout(const Duration(milliseconds: 600));
      return VideoToneMapping.fromEngine(renderer, option);
    } catch (_) {
      return null;
    }
  }

  Future<void> _choosePictureSettings() async {
    final engine = player.platform;
    final previous =
        engine is NativePlayer ? await _currentToneMapping(engine) : null;
    if (!mounted || !canControl) return;
    final choice = await _sidePanel<VideoToneMapping>(Builder(
        builder: (ctx) => buildPlaybackPicturePanel(ctx, current: previous)));
    if (choice == null ||
        choice == previous ||
        engine is! NativePlayer ||
        !mounted ||
        !canControl ||
        !nativeSurface) {
      return;
    }
    try {
      await engine
          .setProperty('tone-mapping', choice.mpvValue)
          .timeout(const Duration(seconds: 1));
      if (await _currentToneMapping(engine) != choice) {
        throw StateError('tone-mapping not confirmed');
      }
      if (mounted && canControl) _showFeedback('色调映射：${choice.label}');
    } catch (_) {
      if (mounted && canControl) _showFeedback('未能确认色调映射切换');
    }
  }

  Future<String?> _readGpuNextOption(
      NativePlayer engine, String property) async {
    if (!nativeSurface || activeItem.isAudio) return null;
    try {
      const timeout = Duration(milliseconds: 600);
      final renderer = await engine.getProperty('current-vo').timeout(timeout);
      if (renderer.trim() != 'gpu-next') return null;
      final value =
          (await engine.getProperty(property).timeout(timeout)).trim();
      return value.isEmpty || value.toLowerCase() == 'n/a' ? null : value;
    } catch (_) {
      return null;
    }
  }

  Future<void> _chooseRenderOption<T, V>({
    required String option,
    required V? original,
    required Future<V?> Function(NativePlayer) read,
    required Widget Function(BuildContext, V?, V?) panel,
    required V Function(T, V) resolve,
    required String Function(V) encode,
    required void Function(V) rememberOriginal,
    required void Function(T) onApplied,
    required String failure,
    bool announceUnchanged = false,
    bool hideIfUnavailable = false,
  }) async {
    final engine = player.platform;
    if (engine is! NativePlayer) return;
    final attempt = _entryAttempt;
    await chooseVideoPictureOption<T, V>(
      isCurrent: () =>
          mounted && canControl && nativeSurface && attempt == _entryAttempt,
      read: () => read(engine),
      original: original,
      choose: (baseline, current) async => hideIfUnavailable && current == null
          ? null
          : _sidePanel<T>(
              Builder(builder: (ctx) => panel(ctx, baseline, current)),
            ),
      resolve: resolve,
      rememberOriginal: rememberOriginal,
      write: (value) => engine
          .setProperty(option, encode(value))
          .timeout(const Duration(seconds: 1)),
      onApplied: onApplied,
      onFailure: () => _showFeedback(failure),
      announceUnchanged: announceUnchanged,
    );
  }

  Future<void> _chooseDownscaling() =>
      _chooseRenderOption<VideoDownscaling, String>(
        option: 'dscale',
        original: _originalDownscaling,
        read: (engine) => _readGpuNextOption(engine, 'dscale'),
        panel: (ctx, original, current) => buildPlaybackDownscalingPanel(ctx,
            original: original!,
            current: current!,
            lastChoice: _lastDownscalingChoice),
        resolve: (choice, baseline) => choice.resolve(baseline),
        encode: (value) => value,
        rememberOriginal: (value) => _originalDownscaling ??= value,
        onApplied: (choice) {
          _lastDownscalingChoice = choice;
          _showFeedback('画面缩小：${choice.label}');
        },
        failure: '未能确认缩小算法切换',
        hideIfUnavailable: true,
        announceUnchanged: true,
      );

  Future<void> _chooseUpscaling() =>
      _chooseRenderOption<VideoUpscaling, String>(
        option: 'scale',
        original: _originalUpscaling,
        read: (engine) => _readGpuNextOption(engine, 'scale'),
        panel: (ctx, original, current) => buildPlaybackUpscalingPanel(ctx,
            original: original, current: current),
        resolve: (choice, baseline) => choice.resolve(baseline),
        encode: (value) => value,
        rememberOriginal: (value) => _originalUpscaling ??= value,
        onApplied: (choice) => _showFeedback('放大算法：${choice.label}'),
        failure: '未能确认放大算法切换',
      );

  Future<void> _chooseDebanding() =>
      _chooseRenderOption<VideoDebanding, VideoDebanding>(
        option: 'deband',
        original: _originalDebanding,
        read: (engine) async => VideoDebanding.fromEngine(
            await _readGpuNextOption(engine, 'deband')),
        panel: (ctx, _, current) =>
            buildPlaybackDebandingPanel(ctx, current: current),
        resolve: (choice, _) => choice,
        encode: (value) => value.mpvValue,
        rememberOriginal: (value) => _originalDebanding ??= value,
        onApplied: (choice) => _showFeedback(choice.label),
        failure: '未能确认去色带切换',
      );

  Future<void> _chooseDithering() =>
      _chooseRenderOption<VideoDithering, String>(
        option: 'dither-depth',
        original: _originalDitherDepth,
        read: (engine) async => VideoDithering.normalize(
            await _readGpuNextOption(engine, 'dither-depth')),
        panel: (ctx, original, current) => buildPlaybackDitheringPanel(ctx,
            original: original,
            current: current,
            lastChoice: _lastDitheringChoice),
        resolve: (choice, baseline) => choice.resolve(baseline),
        encode: (value) => value,
        rememberOriginal: (value) => _originalDitherDepth ??= value,
        onApplied: (choice) {
          _lastDitheringChoice = choice;
          _showFeedback('输出抖动：${choice.label}');
        },
        failure: '未能确认输出抖动切换',
        announceUnchanged: true,
      );

  Future<String?> _readGpuNextChroma(NativePlayer engine) async {
    if (!nativeSurface || activeItem.isAudio) return null;
    try {
      const timeout = Duration(milliseconds: 600);
      final renderer = await engine.getProperty('current-vo').timeout(timeout);
      if (renderer.trim() != 'gpu-next') return null;
      // An empty cscale is a real setting (inherit scale). Check that the
      // option exists first, as media_kit also returns empty for a missing key.
      final kind =
          await engine.getProperty('option-info/cscale/type').timeout(timeout);
      if (kind.trim().toLowerCase() != 'choice') return null;
      final value = await engine.getProperty('options/cscale').timeout(timeout);
      return value.trim();
    } catch (_) {
      return null;
    }
  }

  Future<void> _chooseChromaScaling() =>
      _chooseRenderOption<VideoChromaScaling, String>(
        option: 'cscale',
        original: _originalChroma,
        read: _readGpuNextChroma,
        panel: (ctx, original, current) => buildPlaybackChromaPanel(ctx,
            original: original,
            current: current,
            lastChoice: _lastChromaChoice),
        resolve: (choice, baseline) => choice.resolve(baseline),
        encode: (value) => value,
        rememberOriginal: (value) => _originalChroma ??= value,
        onApplied: (choice) {
          _lastChromaChoice = choice;
          _showFeedback('色度重建：${choice.label}');
        },
        failure: '未能确认色度重建切换',
        announceUnchanged: true,
      );

  Future<void> _choosePicturePreset() async {
    if (_applyingPicturePreset) return;
    final engine = player.platform;
    if (engine is! NativePlayer || !nativeSurface || !canControl) return;
    final attempt = _entryAttempt;
    bool current() =>
        mounted && nativeSurface && canControl && attempt == _entryAttempt;
    final selected = await _sidePanel<VideoPicturePreset>(
        Builder(builder: buildPlaybackPicturePresets));
    if (selected == null || !current() || _applyingPicturePreset) return;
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
    bool current() => _currentEntry(attempt) && nativeSurface;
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
        builder: (ctx) =>
            buildPlaybackStartupPicturePreset(ctx, saved: saved)));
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
    _applyingPicturePreset = true;
    try {
      final scaleRead = _readGpuNextOption(engine, 'scale');
      final chromaRead = _readGpuNextChroma(engine);
      final debandRead = _readGpuNextOption(engine, 'deband');
      final scale = await scaleRead;
      final chroma = await chromaRead;
      final deband = VideoDebanding.fromEngine(await debandRead);
      if (!current()) return;
      if (scale == null || chroma == null || deband == null) {
        if (announce) {
          _showFeedback('当前渲染设置读取不完整，未应用预设');
        }
        return;
      }
      final previous = (scale: scale, chroma: chroma, deband: deband.mpvValue);
      final original = (
        scale: _originalUpscaling ?? scale,
        chroma: _originalChroma ?? chroma,
        deband: (_originalDebanding ?? deband).mpvValue,
      );
      final target = selected.resolve(original);
      _originalUpscaling ??= scale;
      _originalChroma ??= chroma;
      _originalDebanding ??= deband;
      final outcome = await applyPicturePreset(
        previous: previous,
        target: target,
        isCurrent: current,
        write: (option, value) async {
          await engine
              .setProperty(option, value)
              .timeout(const Duration(seconds: 1));
          final actual = option == 'cscale'
              ? await _readGpuNextChroma(engine)
              : await _readGpuNextOption(engine, option);
          return actual == value;
        },
      );
      if (!current()) return;
      switch (outcome) {
        case PicturePresetResult.applied:
          _lastChromaChoice = switch (selected) {
            VideoPicturePreset.original => VideoChromaScaling.original,
            VideoPicturePreset.detail => VideoChromaScaling.ewaLanczos,
            _ => VideoChromaScaling.bilinear,
          };
          if (announce) _showFeedback('画质预设：${selected.label}');
        case PicturePresetResult.restored:
          if (announce) _showFeedback('画质预设未应用，已恢复切换前的设置');
        case PicturePresetResult.recoveryUnconfirmed:
          _showFeedback('未能完整恢复，请在画质中心核对当前设置');
        case PicturePresetResult.interrupted:
          break;
      }
    } finally {
      _applyingPicturePreset = false;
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
    if (!canControl || activeItem.isAudio || _applyingPicturePreset) return;
    final attempt = _entryAttempt;
    final engine = player.platform;
    final saved = _readStartupPicturePreset();
    final current = <VideoPictureControl, String?>{};
    if (engine is NativePlayer && nativeSurface) {
      final tone = _currentToneMapping(engine);
      final scale = _readGpuNextOption(engine, 'scale');
      final downscale = _readGpuNextOption(engine, 'dscale');
      final chroma = _readGpuNextChroma(engine);
      final deband = _readGpuNextOption(engine, 'deband');
      final dither = _readGpuNextOption(engine, 'dither-depth');
      current.addAll({
        VideoPictureControl.tone: (await tone)?.label,
        VideoPictureControl.scale: await scale,
        VideoPictureControl.downscale:
            VideoDownscaling.settingLabel(await downscale),
        VideoPictureControl.chroma:
            VideoChromaScaling.settingLabel(await chroma),
        VideoPictureControl.deband: switch (
            VideoDebanding.fromEngine(await deband)) {
          VideoDebanding.on => '开启',
          VideoDebanding.off => '关闭',
          null => null,
        },
        VideoPictureControl.dither: VideoDithering.settingLabel(await dither),
      });
    }
    const presetInputs = [
      VideoPictureControl.scale,
      VideoPictureControl.chroma,
      VideoPictureControl.deband,
    ];
    if (presetInputs.every((key) => current[key] != null)) {
      current[VideoPictureControl.preset] = '默认、轻量、均衡、细节';
    }
    final startupPreset = await saved;
    if (!mounted || !canControl || attempt != _entryAttempt) return;
    final option = await _sidePanel<VideoPictureControl>(Builder(
        builder: (ctx) => buildPlaybackPictureCenter(ctx,
            current: current, startup: startupPreset)));
    if (option == null || !mounted || !canControl || attempt != _entryAttempt) {
      return;
    }
    switch (option) {
      case VideoPictureControl.diagnostic:
        await _copyPictureDiagnostic(attempt, current);
      case VideoPictureControl.preset:
        await _choosePicturePreset();
      case VideoPictureControl.startup:
        if (startupPreset != null) {
          await _chooseStartupPicturePreset(startupPreset);
        }
      case VideoPictureControl.tone:
        await _choosePictureSettings();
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

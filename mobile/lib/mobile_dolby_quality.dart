import 'dart:async';

import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_path.dart';
import 'package:jellyfin_universal_player/video_tone_mapping_session.dart';

import 'mobile_hdr_diagnostics.dart';
import 'mobile_hdr_format.dart';
import 'mobile_hdr_luminance.dart';
import 'mobile_mpv_hdr_subtitles.dart';
import 'mobile_network_recovery.dart';
import 'mobile_startup_failure.dart';
import 'mobile_startup_timing.dart';

/// mpv owns decode and filters; Android owns the HDR window. Scoped to a
/// single attempt, and restores the original output before falling back.
class MobileDolbyQuality {
  static const compatibleBaseLimit = Duration(seconds: 4);
  static const _sdrToHdrOptions = {
    'options/tone-mapping': 'spline',
    'options/inverse-tone-mapping': 'yes',
    'options/target-prim': 'bt.2020',
    'options/target-trc': 'pq',
  };

  MobileDolbyQuality({
    required this.channel,
    required this.handle,
    required this.read,
    required this.write,
    required this.stop,
    required this.current,
    required this.onLost,
    this.diagnostic,
    this.loadSubtitleFont = MobileMpvSubtitleFont.load,
    this.receivedBytes,
    this.inputLimit = MobileStartupTiming.inputIdleLimit,
    this.verifyLimit = MobileStartupTiming.frameLimit,
    this.poll = MobileStartupTiming.poll,
  });

  final MethodChannel channel;
  final int handle;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final Future<void> Function() stop;
  final bool Function() current;
  final void Function() onLost;
  final void Function(String)? diagnostic;
  final Future<MobileMpvSubtitleFont?> Function() loadSubtitleFont;
  final int? Function()? receivedBytes;
  final Duration inputLimit, verifyLimit, poll;
  final _saved = <String, String>{};
  bool _lost = false, _leaseRequested = false, _opened = false;
  Future<bool>? _close;

  bool get _live => current() && !_lost && _close == null;

  // Android ARM64 heap pointers may carry a top-byte tag. The signed
  // platform-channel integer is only a carrier; only zero means null.
  static bool hasNativeHandle(int handle) => handle != 0;

  String? outputTransfer;
  MobileHdrTargetPeak? _hdrTargetPeak;
  MobileHdrTargetPeak? get hdrTargetPeak => _hdrTargetPeak;
  bool usedCompatibleBase = false;
  bool filtersEnabled = false;
  bool _gpuNext = false;
  late final toneMapping = VideoToneMappingSession(
    readPath: () async {
      final target = outputTransfer;
      if (!_gpuNext || target == null || !await hasLiveSurface()) {
        return videoToneMappingUnavailable;
      }
      return readVideoToneMappingPath(read,
          gpuNextSurface: true,
          windowTarget: target,
          compatibleBase: usedCompatibleBase);
    },
    read: read,
    write: write,
  );
  MobileMpvHdrSubtitles? _hdrSubtitles;
  bool get nativeHdrSubtitles => _hdrSubtitles?.active == true;

  /// Only engine errors with a specific cause can override the frame checks.
  /// A timeout, EOF or unknown format on its own gives no such evidence.
  static MobileStartupIssue? confirmedPlayerFailure(String message) {
    final text = message.toLowerCase();
    if (MobileNetworkRecovery.transientFailure(text) ||
        RegExp(r'\bhttp(?:s)? (?:error |status |returned )?[45]\d\d\b'
                r'|tls handshake failed|could not resolve host|name or service not known')
            .hasMatch(text)) {
      return (kind: MobileStartupFailure.readError, message: '无法读取当前原片');
    }
    if (text.contains('could not find codec parameters') ||
        text.contains('invalid container header') ||
        text.contains('error parsing container') ||
        text.contains('invalid data found when processing input') &&
            text.contains('opening demuxer')) {
      return (
        kind: MobileStartupFailure.containerInvalid,
        message: '容器或轨道解析失败',
      );
    }
    if (text.contains('could not open/initialize audio device') ||
        text.contains('audio output initialization failed')) {
      return (kind: MobileStartupFailure.audioFailed, message: '音频输出初始化失败');
    }
    return null;
  }

  Future<MobileStartupIssue?> start(
    MobileHdrFormat input,
    Map<String, String> pictureOptions,
    Future<void> Function() open, {
    int? dolbyProfile,
    List<String> displayModes = const ['pq'],
    bool gpuNext = false,
    bool localDolbyProcessing = false,
    bool software = false,
    bool dolbyBaseOnly = false,
    MobileHdrFormat? compatibleDolbyBase,
    bool verifyInputTransfer = false,
    bool declaredBt2020Pq = false,
    bool sdrToHdr = false,
    int? hdrPeakOverrideNits,
  }) async {
    if (sdrToHdr &&
        (!gpuNext ||
            input != MobileHdrFormat.sdrBase ||
            dolbyProfile != null)) {
      return (
        kind: MobileStartupFailure.outputChainUnavailable,
        message: 'SDR 转 HDR 需要 SDR 输入和 gpu-next。',
      );
    }
    if (!gpuNext &&
        !const {MobileHdrFormat.hdr10, MobileHdrFormat.hlg}.contains(input)) {
      return (
        kind: MobileStartupFailure.outputChainUnavailable,
        message: '没有适用的画质输出。',
      );
    }
    final modes = sdrToHdr ? const ['pq'] : displayModes;
    var kind = MobileStartupFailure.surfaceUnavailable;
    var failure = '未取得画质渲染窗口';
    MobileStartupIssue failed() => (
          kind: _lost ? MobileStartupFailure.surfaceUnavailable : kind,
          message: _lost ? '画质渲染窗口已丢失' : failure,
        );
    _gpuNext = gpuNext;
    filtersEnabled = gpuNext && pictureOptions.isNotEmpty;
    final startupClock = Stopwatch()..start();
    var stage = 'acquire-window';
    var lastCheck = 'no-state';
    var ready = false;
    Future<T?> readSurface<T>(String method, {bool polling = false}) async {
      try {
        return await channel
            .invokeMethod<T>(method)
            .timeout(const Duration(milliseconds: 450));
      } on TimeoutException {
        diagnostic?.call('libmpv surface-check failed method=$method '
            'type=TimeoutException elapsedMs=${startupClock.elapsedMilliseconds}');
        if (polling) return null;
        rethrow;
      } catch (error) {
        diagnostic?.call('libmpv surface-check failed method=$method '
            'type=${error.runtimeType} elapsedMs=${startupClock.elapsedMilliseconds}');
        rethrow;
      }
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'surfaceLost' && _close == null) {
        _lost = true;
        diagnostic?.call('libmpv surface-lost '
            'reason=${startupStateValue("${call.arguments ?? ''}")} stage=$stage');
        onLost();
      }
    });
    try {
      final deadline = Stopwatch()..start();
      while (_live && deadline.elapsed < MobileStartupTiming.surfaceLimit) {
        _leaseRequested = true;
        final acquired = await channel.invokeMethod<Object?>('acquireMpvPq', {
          'handle': handle,
          'modes': modes,
          'gpuNext': gpuNext,
          if (diagnostic != null) 'diagnose': true,
        }).timeout(const Duration(milliseconds: 450));
        if (acquired == false) {
          failure = '系统显示窗口或 gpu-next 初始化失败';
          return failed();
        }
        if (acquired is String && modes.contains(acquired)) {
          diagnostic?.call(
              'libmpv renderer-acquired gpuNext=$gpuNext output=$acquired');
          final hdrOutput = acquired != 'sdr';
          outputTransfer = acquired;
          kind = MobileStartupFailure.outputChainUnavailable;
          final hdrPeak = hdrOutput
              ? MobileHdrTargetPeak.resolve(
                  manualNits: hdrPeakOverrideNits,
                  systemNits: MobileHdrTargetPeak.isValid(hdrPeakOverrideNits)
                      ? null
                      : (await AndroidHdrDisplayCapabilities.read())
                          ?.desiredMaxLuminance,
                )
              : null;
          final targetPeak = hdrPeak?.nits.toString() ?? '100';
          final sdrToHdrOptions = {
            ..._sdrToHdrOptions,
            'options/target-peak': targetPeak,
          };
          final settings = <String, String>{
            'options/vo': 'libmpv',
            // Media Kit initializes vid=no; our render API surface doesn't
            // attach its VideoController, which normally enables video.
            'vid': 'auto',
            'options/hwdec': software ? 'no' : 'mediacodec-copy',
            // mpv forces video EOF if no hardware decoder is selected and
            // software fallback is disabled, even with hwdec=no.
            'options/hwdec-software-fallback': software ? 'yes' : 'no',
            'options/target-prim': hdrOutput ? 'bt.2020' : 'bt.709',
            'options/target-trc': hdrOutput ? acquired : 'srgb',
            if (!gpuNext || dolbyBaseOnly)
              'options/vf': 'format=dolbyvision=no',
            for (final entry in pictureOptions.entries)
              'options/${entry.key}': entry.value,
            if (sdrToHdr)
              ...sdrToHdrOptions
            else
              'options/target-peak': targetPeak,
            'mute': 'yes',
          };
          for (final setting in settings.entries) {
            if (!_live) return failed();
            stage = 'configure:${setting.key}';
            failure = '画质参数设置失败（${setting.key}）';
            _saved[setting.key] = await read(setting.key);
            await write(setting.key, setting.value);
          }
          if (sdrToHdr) {
            // libmpv's render API does not expose video-target-params here.
            // Confirm the configured target, then require an EGL submission.
            for (final option in sdrToHdrOptions.entries) {
              stage = 'verify:${option.key}';
              if (!_live) return failed();
              if ((await read(option.key)).trim() != option.value) {
                failure = 'SDR 转 HDR 参数未生效（${option.key}）';
                return failed();
              }
            }
          }
          _hdrTargetPeak = hdrPeak;
          if (!_live) return failed();
          stage = 'verify-decoder-options';
          kind = MobileStartupFailure.decoderOrNoFrame;
          if ((await read('vid')).trim() != 'auto') {
            failure = 'Vidzer 无法启用视频轨';
            return failed();
          }
          if (software && (await read('options/hwdec')).trim() != 'no') {
            failure = 'Vidzer 未能关闭硬解';
            return failed();
          }
          if (gpuNext && hdrOutput) {
            final subtitles = _hdrSubtitles = MobileMpvHdrSubtitles(
              read: read,
              write: write,
              current: () => _live,
              loadFont: loadSubtitleFont,
            );
            final enabled = await subtitles.enable();
            diagnostic?.call('libmpv native HDR subtitles enabled=$enabled');
          }
          if (!_live) return failed();
          _opened = true;
          stage = 'open-source';
          failure = '未能打开原片';
          await open();
          diagnostic?.call('libmpv open-command-complete software=$software');
          failure = '未收到视频输入格式';
          stage = 'video-input-check';
          final inputDeadline = Stopwatch()..start();
          final inputReady = await MobileStartupTiming.waitForMpvVideo(
            read: read,
            current: () => _live,
            receivedBytes: receivedBytes,
            idleLimit: inputLimit,
            poll: poll,
          );
          if (!_live) return failed();
          if (!inputReady) {
            stage = 'input-format-deadline';
            diagnostic?.call('libmpv input-format timeout '
                'elapsedMs=${inputDeadline.elapsedMilliseconds}');
            return failed();
          }
          diagnostic?.call('libmpv input-format-ready '
              'elapsedMs=${inputDeadline.elapsedMilliseconds}');
          failure = '未收到解码状态';
          stage = 'first-frame-check';
          final frames = Stopwatch()..start();
          int? framesBeforeBase;
          int? framesBeforePqRepair;
          MobileStartupIssue? dolbyFailure;
          var reportedOutput = false;
          var reportedSubmission = false;
          var outputSeen = false;
          while (_live) {
            if (frames.elapsed >= verifyLimit && framesBeforeBase == null) {
              if (compatibleDolbyBase == null) break;
              stage = 'compatible-base-switch';
              if (kind == MobileStartupFailure.noDolbyMetadata) {
                dolbyFailure = failed();
              }
              final count = await readSurface<int>('mpvFrameCount');
              _saved['options/vf'] = await read('options/vf');
              if (!_live || count == null) break;
              // Reconfigure the existing filter chain on the same source.
              await write(
                  'options/vf', 'format=dolbyvision=no:enhancement-layer=no');
              framesBeforeBase = count;
              frames.reset();
              stage = 'compatible-base-check';
              diagnostic?.call('libmpv requesting compatible Dolby base');
            }
            if (framesBeforeBase != null &&
                frames.elapsed >= compatibleBaseLimit) {
              break;
            }
            final state = await Future.wait([
              read('current-vo'),
              read('hwdec-current'),
              read('video-out-params/gamma'),
              read('video-out-params/pixelformat'),
              // The stream Profile is selected separately. Per-frame RPU
              // presence is exposed by the Dolby color system, not a Profile property.
              read('video-out-params/colormatrix'),
              readSurface<bool>('pqShown', polling: true),
              if (framesBeforeBase != null || framesBeforePqRepair != null)
                readSurface<int>('mpvFrameCount', polling: true),
            ]);
            final pixel = '${state[3]}'.trim();
            if (!outputSeen && pixel.isNotEmpty) {
              outputSeen = true;
              if (framesBeforeBase == null) frames.reset();
            }
            if (state[5] == null) {
              // The Android UI thread can answer late under decoder load.
              // A missed poll is neither a closed window nor a failed frame.
              await Future<void>.delayed(poll);
              continue;
            }
            final matrix = '${state[4]}'.trim().toLowerCase();
            final baseSignal = sdrToHdr
                ? _isSdrTransfer('${state[2]}') && matrix != 'dolbyvision'
                : !verifyInputTransfer || hasBaseTransfer(input, '${state[2]}');
            if (declaredBt2020Pq &&
                !baseSignal &&
                framesBeforePqRepair == null &&
                is10Bit420('${state[3]}') &&
                (await read('video-dec-params/gamma')).trim() == 'auto') {
              // The decoder has no transfer flag, while original metadata
              // explicitly declares PQ. Label the existing samples before
              // gpu-next processes them, then verify a newly submitted frame.
              final count =
                  await readSurface<int>('mpvFrameCount', polling: true);
              if (count != null && _live) {
                final filters = await read('options/vf');
                _saved.putIfAbsent('options/vf', () => filters);
                await write(
                    'options/vf',
                    [
                      'format=gamma=pq:primaries=bt.2020:colormatrix=bt.2020-ncl',
                      if (filters.isNotEmpty) filters,
                    ].join(','));
                framesBeforePqRepair = count;
                diagnostic?.call(
                    'libmpv applying declared BT.2020 PQ to an untagged 10-bit decoded frame');
                continue;
              }
            }
            // An HDR window can be valid even when the copy decoder returned
            // an 8-bit frame and lost the input transfer function.
            final lostHdrAtDecode = verifyInputTransfer &&
                !baseSignal &&
                !software &&
                isEightBitYuv(await read('video-params/pixelformat'));
            final processed = gpuNext
                ? baseSignal &&
                    acceptsProcessedFrame(dolbyProfile, '${state[0]}',
                        '${state[1]}', '${state[3]}', '${state[4]}',
                        localDolbyProcessing: localDolbyProcessing,
                        software: software)
                : acceptsFrame(input, '${state[0]}', '${state[1]}',
                    '${state[2]}', '${state[3]}');
            final decoder = '${state[1]}'.trim();
            final expected = software ? 'FFmpeg 软解' : 'mediacodec-copy';
            final decoderMatches = software
                ? const {'', 'no'}.contains(decoder)
                : decoder == expected;
            if (diagnostic != null) {
              if (!reportedOutput && pixel.isNotEmpty) {
                reportedOutput = true;
                diagnostic?.call(
                    'libmpv video-output pixel=${startupStateValue(pixel)} '
                    'transfer=${startupStateValue("${state[2]}")}');
              }
              if (!reportedSubmission && state[5] == true) {
                reportedSubmission = true;
                diagnostic?.call('libmpv GPU first-frame submitted');
              }
            }
            final baseReady = compatibleDolbyBase != null &&
                matrix.isNotEmpty &&
                matrix != 'dolbyvision' &&
                hasCompatibleBaseFrame(
                    compatibleDolbyBase, '${state[2]}', pixel) &&
                acceptsProcessedFrame(
                    null, '${state[0]}', decoder, pixel, matrix,
                    software: software);
            final firstFrame = state[5] == true &&
                (framesBeforeBase == null ||
                    (state[6] is int &&
                        (state[6] as int) > framesBeforeBase)) &&
                (framesBeforePqRepair == null ||
                    (state[6] is int &&
                        (state[6] as int) > framesBeforePqRepair));
            if (diagnostic != null) {
              lastCheck = 'vo=${startupStateValue("${state[0]}")} '
                  'hwdec=${startupStateValue(decoder)} pixel=${startupStateValue(pixel)} '
                  'transfer=${startupStateValue("${state[2]}")} matrix=${startupStateValue(matrix)} '
                  'pqShown=${state[5]} decoderMatches=$decoderMatches '
                  'transferMatches=$baseSignal frameMatches=$processed compatibleBase=$baseReady';
            }
            final safeMatrix = const {
              'dolbyvision',
              'bt.2020-ncl',
              'bt.2020-cl',
              'bt.709',
              'bt.601',
            }.contains(matrix)
                ? matrix
                : '未报告';
            (kind, failure) = switch ((decoderMatches, pixel, state[5])) {
              (false, _, _) || (_, '', _) => (
                  MobileStartupFailure.decoderOrNoFrame,
                  '未取得 $expected 的视频帧',
                ),
              (_, _, false) => (
                  MobileStartupFailure.notPresented,
                  '已出帧，GPU 未提交画面',
                ),
              (_, _, true)
                  when dolbyProfile != null &&
                      matrix.isNotEmpty &&
                      matrix != 'dolbyvision' &&
                      framesBeforeBase == null =>
                (
                  MobileStartupFailure.noDolbyMetadata,
                  '已提交画面，但视频帧未报告杜比色彩数据（$safeMatrix）',
                ),
              (_, _, true) when lostHdrAtDecode => (
                  MobileStartupFailure.decoderOrNoFrame,
                  '硬解返回 8-bit 视频帧，未保留原片 HDR 传递函数',
                ),
              (_, _, true) when !baseSignal => (
                  MobileStartupFailure.outputChainUnavailable,
                  sdrToHdr
                      ? '视频帧未报告 SDR 色彩，未通过 SDR 转 HDR 验收'
                      : '画面未通过所选 HDR 输出的色彩验收',
                ),
              (_, _, true) => (
                  MobileStartupFailure.decoderOrNoFrame,
                  '已提交画面，但输出验收未通过',
                ),
              _ => (MobileStartupFailure.decoderOrNoFrame, '首帧验收原因未明'),
            };
            if (_live &&
                firstFrame &&
                (baseReady || (framesBeforeBase == null && processed))) {
              usedCompatibleBase = baseReady;
              if (usedCompatibleBase) {
                diagnostic?.call('libmpv compatible Dolby base verified');
              }
              diagnostic?.call('libmpv startup verified');
              stage = 'unmute';
              await write('mute', _saved['mute'] ?? 'no');
              ready = _live;
              return ready ? null : failed();
            }
            await Future<void>.delayed(poll);
          }
          if (_live && stage != 'compatible-base-switch') {
            stage = 'first-frame-deadline';
          }
          if (diagnostic != null && _live) {
            final selected = startupStateValue(await read('vid'));
            final decoder = startupStateValue(await read('video-codec'));
            final decoded =
                startupStateValue(await read('video-params/pixelformat'));
            diagnostic?.call('libmpv startup timeout selectedVideo=$selected '
                'codec=$decoder decodedPixel=$decoded output=$reportedOutput '
                'submitted=$reportedSubmission');
          }
          return kind == MobileStartupFailure.decoderOrNoFrame && !_lost
              ? dolbyFailure ?? failed()
              : failed();
        }
        await Future<void>.delayed(const Duration(milliseconds: 90));
      }
      if (_live) stage = 'acquire-window-deadline';
    } on Exception catch (error) {
      failure += '（$stage · ${error.runtimeType}）';
      diagnostic?.call(
          'libmpv startup exception stage=$stage type=${error.runtimeType}');
    } finally {
      if (!ready) {
        diagnostic?.call(
            'libmpv startup exit stage=$stage elapsedMs=${startupClock.elapsedMilliseconds} '
            'current=${current()} surfaceLost=$_lost closing=${_close != null} $lastCheck');
      }
    }
    return failed();
  }

  static String startupStateValue(String raw) {
    final value = raw.trim();
    return RegExp(r'^[A-Za-z0-9_.+-]{1,24}$').hasMatch(value) ? value : '未报告';
  }

  static bool _isSdrTransfer(String value) => const {
        'bt.1886',
        'srgb',
        'gamma1.8',
        'gamma2.0',
        'gamma2.2',
        'gamma2.4',
        'gamma2.6',
        'gamma2.8',
        'prophoto',
      }.contains(value.trim().toLowerCase());

  static bool acceptsProcessedFrame(int? profile, String vo, String hwdec,
          String pixelFormat, String colorMatrix,
          {bool localDolbyProcessing = false, bool software = false}) =>
      vo.trim() == 'libmpv' &&
      (software
          ? const {'', 'no'}.contains(hwdec.trim())
          : hwdec.trim() == 'mediacodec-copy') &&
      pixelFormat.trim().isNotEmpty &&
      (profile == null ||
          (colorMatrix.trim().toLowerCase() == 'dolbyvision' &&
              (localDolbyProcessing || is10Bit420(pixelFormat))));

  static bool hasBaseTransfer(MobileHdrFormat base, String gamma) {
    final transfer = gamma.trim().toLowerCase();
    return switch (base) {
      MobileHdrFormat.hdr10 =>
        const {'pq', 'st2084', 'smpte2084'}.contains(transfer),
      MobileHdrFormat.hlg => const {'hlg', 'arib-std-b67'}.contains(transfer),
      _ => false,
    };
  }

  static bool hasCompatibleBaseFrame(
      MobileHdrFormat base, String gamma, String pixelFormat) {
    if (base == MobileHdrFormat.sdrBase) {
      return const {'bt.1886', 'bt.709', 'srgb', 'gamma2.2', 'gamma2.4'}
          .contains(gamma.trim().toLowerCase());
    }
    return hasBaseTransfer(base, gamma) && is10Bit420(pixelFormat);
  }

  static bool is10Bit420(String pixelFormat) =>
      RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
          .hasMatch(pixelFormat.trim().toLowerCase());

  static bool isEightBitYuv(String pixelFormat) => const {
        'nv12',
        'nv21',
        'yuv420p',
        'yuv422p',
        'yuv444p'
      }.contains(pixelFormat.trim().toLowerCase());

  static bool acceptsFrame(
    MobileHdrFormat base,
    String vo,
    String hwdec,
    String gamma,
    String pixelFormat,
  ) {
    return vo.trim() == 'libmpv' &&
        hwdec.trim() == 'mediacodec-copy' &&
        hasBaseTransfer(base, gamma) &&
        is10Bit420(pixelFormat);
  }

  Future<bool> hasLiveSurface() async {
    if (!_live || outputTransfer == null) return false;
    try {
      return await channel
                  .invokeMethod<bool>('mpvValid')
                  .timeout(const Duration(milliseconds: 450)) ==
              true &&
          _live;
    } on Exception {
      return false;
    }
  }

  Future<bool> close() => _close ??= _shutdown();

  Future<bool> _shutdown() async {
    bool ok = await toneMapping.reset();
    try {
      if (_opened) await stop();
    } on Exception catch (error) {
      diagnostic?.call('libmpv cleanup failed type=${error.runtimeType}');
      ok = false;
    }
    try {
      if (_leaseRequested) {
        await channel
            .invokeMethod<void>('releaseMpvPq')
            .timeout(const Duration(seconds: 2));
      }
    } on Exception catch (error) {
      diagnostic?.call('libmpv cleanup failed type=${error.runtimeType}');
      ok = false;
    }
    if (await _hdrSubtitles?.close() == false) ok = false;
    for (final entry in _saved.entries.toList().reversed) {
      try {
        await write(entry.key, entry.value);
      } on Exception catch (error) {
        diagnostic
            ?.call('libmpv option restore failed type=${error.runtimeType}');
        ok = false;
      }
    }
    channel.setMethodCallHandler(null);
    return ok;
  }
}

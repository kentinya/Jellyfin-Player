import 'dart:async';

import 'package:flutter/services.dart';

import 'mobile_hdr_format.dart';

/// mpv owns decode and filters; Android owns the HDR window. Scoped to a
/// single attempt, and restores the original output before falling back.
class MobileDolbyQuality {
  MobileDolbyQuality({
    required this.channel,
    required this.handle,
    required this.read,
    required this.write,
    required this.stop,
    required this.current,
    required this.onLost,
    this.diagnostic,
  });

  final MethodChannel channel;
  final int handle;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final Future<void> Function() stop;
  final bool Function() current;
  final void Function() onLost;
  final void Function(String)? diagnostic;
  final _saved = <String, String>{};
  bool _lost = false, _leaseRequested = false, _opened = false;
  Future<bool>? _close;

  bool get _live => current() && !_lost && _close == null;

  // Android ARM64 heap pointers may carry a top-byte tag. The signed
  // platform-channel integer is only a carrier; only zero means null.
  static bool hasNativeHandle(int handle) => handle != 0;

  String? outputTransfer;
  bool filtersEnabled = false;
  String failure = '未取得画质渲染窗口';

  /// The player error stream also carries audio and transient codec logs.
  static bool abortOnPlayerError({required bool networkFailure}) =>
      networkFailure;

  Future<bool> start(
    MobileHdrFormat input,
    Map<String, String> pictureOptions,
    Future<void> Function() open, {
    int? dolbyProfile,
    List<String> displayModes = const ['pq'],
    bool gpuNext = false,
    bool allow8BitDolby = false,
    bool trustDolbyFrameMetadata = false,
    bool manualSoftware = false,
    bool preferDav1d = false,
    bool dolbyBaseOnly = false,
    bool discardDolbyEnhancementLayer = false,
    bool verifyInputTransfer = false,
    bool directDecode = false,
  }) async {
    if (!gpuNext && !const {MobileHdrFormat.hdr10, MobileHdrFormat.hlg}.contains(input)) {
      return false;
    }
    filtersEnabled = gpuNext && pictureOptions.isNotEmpty;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'surfaceLost' && _close == null) {
        _lost = true;
        onLost();
      }
    });
    try {
      final deadline = Stopwatch()..start();
      while (_live && deadline.elapsed < const Duration(seconds: 2)) {
        _leaseRequested = true;
        final acquired = await channel.invokeMethod<Object?>('acquireMpvPq', {
          'handle': handle, 'modes': displayModes, 'gpuNext': gpuNext,
        }).timeout(const Duration(milliseconds: 450));
        if (acquired == false) {
          failure = '系统显示窗口或 gpu-next 初始化失败';
          return false;
        }
        if (acquired is String && displayModes.contains(acquired)) {
          diagnostic?.call('libmpv renderer-acquired gpuNext=$gpuNext output=$acquired');
          final hdrOutput = acquired != 'sdr';
          outputTransfer = acquired;
          final settings = {
            'options/vo': 'libmpv',
            // Media Kit initializes vid=no; our render API surface doesn't
            // attach its VideoController, which normally enables video.
            'vid': 'auto',
            'options/hwdec': manualSoftware ? 'no' :
                directDecode ? 'mediacodec' : 'mediacodec-copy',
            // mpv forces video EOF if no hardware decoder is selected and
            // software fallback is disabled, even with hwdec=no.
            'options/hwdec-software-fallback': manualSoftware ? 'yes' : 'no',
            if (manualSoftware && preferDav1d)
              'options/vd': 'lavc:libdav1d',
            'options/target-prim': hdrOutput ? 'bt.2020' : 'bt.709',
            'options/target-trc': hdrOutput ? acquired : 'srgb',
            'options/target-peak': hdrOutput ? '1000' : '100',
            if (!gpuNext || dolbyBaseOnly) 'options/vf': 'format=dolbyvision=no',
            if (discardDolbyEnhancementLayer) 'options/vd-lavc-dovi-fel': 'no',
            for (final entry in pictureOptions.entries)
              'options/${entry.key}': entry.value,
            'mute': 'yes',
          };
          for (final setting in settings.entries) {
            if (!_live) return false;
            failure = '画质参数设置失败（${setting.key}）';
            _saved[setting.key] = await read(setting.key);
            await write(setting.key, setting.value);
          }
          if (!_live) return false;
          if ((await read('vid')).trim() != 'auto') {
            failure = 'Vidzer 无法启用视频轨';
            return false;
          }
          if (manualSoftware && (await read('options/hwdec')).trim() != 'no') {
            failure = 'Vidzer 未能关闭硬解';
            return false;
          }
          _opened = true;
          failure = '未能打开原片';
          await open();
          diagnostic?.call('libmpv open-command-complete software=$manualSoftware');
          failure = '未收到解码状态';
          final frames = Stopwatch()..start();
          var reportedOutput = false;
          var reportedSubmission = false;
          while (_live && frames.elapsed < const Duration(seconds: 6)) {
            final state = await Future.wait([
              read('current-vo'),
              read('hwdec-current'),
              read('video-out-params/gamma'),
              read('video-out-params/pixelformat'),
              // The stream Profile is selected separately. Per-frame RPU
              // presence is exposed by the Dolby color system, not a Profile property.
              read('video-out-params/colormatrix'),
              channel.invokeMethod<bool>('pqShown')
                  .timeout(const Duration(milliseconds: 450)),
            ]);
            final baseSignal = !verifyInputTransfer ||
                hasBaseTransfer(input, '${state[2]}');
            final processed = gpuNext
                ? baseSignal && acceptsProcessedFrame(dolbyProfile, '${state[0]}', '${state[1]}',
                    '${state[3]}', '${state[4]}', allow8BitDolby: allow8BitDolby,
                    trustDolbyFrameMetadata: trustDolbyFrameMetadata,
                    manualSoftware: manualSoftware, directDecode: directDecode)
                : acceptsFrame(input, '${state[0]}', '${state[1]}',
                    '${state[2]}', '${state[3]}');
            final decoder = '${state[1]}'.trim();
            final expected = manualSoftware ? 'FFmpeg 软解' :
                directDecode ? 'mediacodec' : 'mediacodec-copy';
            final decoderMatches = manualSoftware
                ? const {'', 'no'}.contains(decoder) : decoder == expected;
            final pixel = '${state[3]}'.trim();
            if (diagnostic != null) {
              if (!reportedOutput && pixel.isNotEmpty) {
                reportedOutput = true;
                diagnostic?.call('libmpv video-output pixel=${startupStateValue(pixel)} '
                    'transfer=${startupStateValue("${state[2]}")}');
              }
              if (!reportedSubmission && state[5] == true) {
                reportedSubmission = true;
                diagnostic?.call('libmpv GPU first-frame submitted');
              }
            }
            final matrix = '${state[4]}'.trim().toLowerCase();
            final safeMatrix = const {
              'dolbyvision', 'bt.2020-ncl', 'bt.2020-cl', 'bt.709', 'bt.601',
            }.contains(matrix) ? matrix : '未报告';
            failure = !decoderMatches || pixel.isEmpty
                ? '未取得 $expected 的视频帧'
                : state[5] != true
                    ? '硬解已出帧，GPU 未提交画面'
                    : dolbyProfile != null && matrix != 'dolbyvision'
                        ? 'GPU 已提交画面，但视频帧未报告杜比色彩数据（$safeMatrix）'
                        : 'GPU 已提交画面，但片源格式未通过检查';
            if (_live && state[5] == true && processed) {
              diagnostic?.call('libmpv startup verified');
              await write('mute', _saved['mute'] ?? 'no');
              return _live;
            }
            await Future<void>.delayed(const Duration(milliseconds: 90));
          }
          if (_live && manualSoftware) {
            final detail = await Future.wait([
              read('hwdec-current'),
              read('core-idle'),
              read('paused-for-cache'),
              read('demuxer-cache-time'),
              read('video-params/pixelformat'),
              read('video-out-params/pixelformat'),
            ]);
            if (_live) {
              final values = detail.map(startupStateValue).toList();
              failure += '\n硬解 ${values[0]} · 空闲 ${values[1]}'
                  ' · 缓冲暂停 ${values[2]} · 缓存秒数 ${values[3]}'
                  '\n解码像素 ${values[4]} · 输出像素 ${values[5]}';
              if (preferDav1d) failure += ' · 选用 dav1d';
            }
          }
          if (diagnostic != null && _live) {
            final selected = startupStateValue(await read('vid'));
            final decoder = startupStateValue(await read('video-codec'));
            final decoded = startupStateValue(await read('video-params/pixelformat'));
            diagnostic?.call('libmpv startup timeout selectedVideo=$selected '
                'codec=$decoder decodedPixel=$decoded output=$reportedOutput '
                'submitted=$reportedSubmission');
          }
          return false;
        }
        await Future<void>.delayed(const Duration(milliseconds: 90));
      }
    } catch (_) {
      // Caller restores the original playback path after the renderer closes.
    }
    return false;
  }

  static String startupStateValue(String raw) {
    final value = raw.trim();
    return RegExp(r'^[A-Za-z0-9_.+-]{1,24}$').hasMatch(value) ? value : '未报告';
  }

  static bool acceptsProcessedFrame(
    int? profile, String vo, String hwdec, String pixelFormat, String colorMatrix,
    {bool allow8BitDolby = false, bool trustDolbyFrameMetadata = false,
      bool manualSoftware = false, bool directDecode = false}
  ) => vo.trim() == 'libmpv' &&
      (manualSoftware ? const {'', 'no'}.contains(hwdec.trim()) :
        hwdec.trim() == (directDecode ? 'mediacodec' : 'mediacodec-copy')) &&
      pixelFormat.trim().isNotEmpty &&
      (profile == null ||
          (colorMatrix.trim().toLowerCase() == 'dolbyvision' &&
              (allow8BitDolby || (const {5, 8}.contains(profile) && trustDolbyFrameMetadata) ||
                  (directDecode && pixelFormat.trim() == 'mediacodec') || RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
                  .hasMatch(pixelFormat.trim().toLowerCase()))));

  static bool hasBaseTransfer(MobileHdrFormat base, String gamma) {
    final transfer = gamma.trim().toLowerCase();
    return switch (base) {
      MobileHdrFormat.hdr10 => const {'pq', 'st2084', 'smpte2084'}.contains(transfer),
      MobileHdrFormat.hlg => const {'hlg', 'arib-std-b67'}.contains(transfer),
      _ => false,
    };
  }

  static bool acceptsFrame(
    MobileHdrFormat base, String vo, String hwdec, String gamma, String pixelFormat,
  ) {
    return vo.trim() == 'libmpv' && hwdec.trim() == 'mediacodec-copy' &&
        hasBaseTransfer(base, gamma) && RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
            .hasMatch(pixelFormat.trim().toLowerCase());
  }

  Future<bool> close() => _close ??= _shutdown();

  Future<bool> _shutdown() async {
    bool ok = true;
    try {
      if (_opened) await stop();
    } catch (_) { ok = false; }
    try {
      if (_leaseRequested) {
        await channel.invokeMethod<void>('releaseMpvPq')
            .timeout(const Duration(seconds: 2));
      }
    } catch (_) { ok = false; }
    for (final entry in _saved.entries.toList().reversed) {
      try {
        await write(entry.key, entry.value);
      } catch (_) { ok = false; }
    }
    channel.setMethodCallHandler(null);
    return ok;
  }
}

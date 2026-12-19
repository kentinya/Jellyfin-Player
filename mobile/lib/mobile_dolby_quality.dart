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
  });

  final MethodChannel channel;
  final int handle;
  final Future<String> Function(String) read;
  final Future<void> Function(String, String) write;
  final Future<void> Function() stop;
  final bool Function() current;
  final void Function() onLost;
  final _saved = <String, String>{};
  bool _lost = false, _leaseRequested = false, _opened = false;
  Future<bool>? _close;

  bool get _live => current() && !_lost && _close == null;

  String? outputTransfer;

  Future<bool> start(
    MobileHdrFormat input,
    Map<String, String> pictureOptions,
    Future<void> Function() open, {
    int? dolbyProfile,
    List<String> displayModes = const ['pq'],
    bool gpuNext = false,
    bool allow8BitDolby = false,
  }) async {
    if (!gpuNext && !const {MobileHdrFormat.hdr10, MobileHdrFormat.hlg}.contains(input)) {
      return false;
    }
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
        if (acquired == false) return false;
        if (acquired is String && displayModes.contains(acquired)) {
          final hdrOutput = acquired != 'sdr';
          outputTransfer = acquired;
          final settings = {
            'options/vo': 'libmpv',
            'options/hwdec': 'mediacodec-copy',
            'options/hwdec-software-fallback': 'no',
            'options/target-prim': hdrOutput ? 'bt.2020' : 'bt.709',
            'options/target-trc': hdrOutput ? acquired : 'srgb',
            'options/target-peak': hdrOutput ? '1000' : '100',
            if (!gpuNext) 'options/vf': 'format=dolbyvision=no',
            if (gpuNext && dolbyProfile == 7) 'options/vd-lavc-dovi-fel': 'no',
            for (final entry in pictureOptions.entries)
              'options/${entry.key}': entry.value,
            'mute': 'yes',
          };
          for (final setting in settings.entries) {
            if (!_live) return false;
            _saved[setting.key] = await read(setting.key);
            await write(setting.key, setting.value);
          }
          if (!_live) return false;
          _opened = true;
          await open();
          final frames = Stopwatch()..start();
          while (_live && frames.elapsed < const Duration(seconds: 6)) {
            final state = await Future.wait([
              read('current-vo'),
              read('hwdec-current'),
              read('video-out-params/gamma'),
              read('video-out-params/pixelformat'),
              read('video-out-params/dolby-vision-profile'),
              channel.invokeMethod<bool>('pqShown')
                  .timeout(const Duration(milliseconds: 450)),
            ]);
            final processed = gpuNext
                ? acceptsProcessedFrame(dolbyProfile, '${state[0]}', '${state[1]}',
                    '${state[3]}', '${state[4]}', allow8BitDolby: allow8BitDolby)
                : acceptsFrame(input, '${state[0]}', '${state[1]}',
                    '${state[2]}', '${state[3]}');
            if (_live && state[5] == true && processed) {
              await write('mute', _saved['mute'] ?? 'no');
              return _live;
            }
            await Future<void>.delayed(const Duration(milliseconds: 90));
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

  static bool acceptsProcessedFrame(
    int? profile, String vo, String hwdec, String pixelFormat, String frameProfile,
    {bool allow8BitDolby = false}
  ) => vo.trim() == 'libmpv' && hwdec.trim() == 'mediacodec-copy' &&
      pixelFormat.trim().isNotEmpty &&
      (profile == null ||
          (int.tryParse(frameProfile.trim()) == profile &&
              (allow8BitDolby || RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
                  .hasMatch(pixelFormat.trim().toLowerCase()))));

  static bool acceptsFrame(
    MobileHdrFormat base, String vo, String hwdec, String gamma, String pixelFormat,
  ) {
    final transfer = gamma.trim().toLowerCase();
    final validTransfer = switch (base) {
      MobileHdrFormat.hdr10 => const {'pq', 'st2084', 'smpte2084'}.contains(transfer),
      MobileHdrFormat.hlg => const {'hlg', 'arib-std-b67'}.contains(transfer),
      _ => false,
    };
    return vo.trim() == 'libmpv' && hwdec.trim() == 'mediacodec-copy' &&
        validTransfer && RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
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
)
                  .hasMatch(pixelFormat.trim().toLowerCase()))));

  static bool acceptsFrame(
    MobileHdrFormat base, String vo, String hwdec, String gamma, String pixelFormat,
  ) {
    final transfer = gamma.trim().toLowerCase();
    final validTransfer = switch (base) {
      MobileHdrFormat.hdr10 => const {'pq', 'st2084', 'smpte2084'}.contains(transfer),
      MobileHdrFormat.hlg => const {'hlg', 'arib-std-b67'}.contains(transfer),
      _ => false,
    };
    return vo.trim() == 'libmpv' && hwdec.trim() == 'mediacodec-copy' &&
        validTransfer && RegExp(r'^(?:p010(?:le|be)?|p016(?:le|be)?|yuv420p10(?:le|be)?)$')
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

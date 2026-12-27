import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';
import 'package:jellyfin_universal_player/playback_probe.dart';
import 'package:jellyfin_universal_player/video_audio_timing.dart';
import 'package:jellyfin_universal_player/video_refresh_match.dart';
import 'package:jellyfin_universal_player/video_stutter_sample.dart';

class AndroidDisplayTiming {
  const AndroidDisplayTiming({this.refreshHz, this.modeHz, this.requestedHz});
  final double? refreshHz, modeHz, requestedHz;

  Map<String, String> get rows {
    String format(double? hz) =>
        hz == null ? '未报告' : '${hz.toStringAsFixed(3)} Hz';
    return {
      '安卓报告的当前刷新率': format(refreshHz),
      if (modeHz != null) '当前显示模式标称刷新率': format(modeHz),
      if (requestedHz != null) '请求的刷新率（不代表已切换）': format(requestedHz),
    };
  }

  static const _channel = MethodChannel(
    'app.jellyfincinema/android_video_capabilities',
  );

  static AndroidDisplayTiming parse(Object? value) {
    double? rate(Object? candidate) {
      final n = candidate is num ? candidate.toDouble() : null;
      return n != null && n.isFinite && n >= 1 && n <= 1000 ? n : null;
    }

    return value is Map
        ? AndroidDisplayTiming(
            refreshHz: rate(value['refreshHz']),
            modeHz: rate(value['modeHz']),
            requestedHz: rate(value['requestedHz']),
          )
        : const AndroidDisplayTiming();
  }

  static Future<AndroidDisplayTiming> read() async {
    try {
      return parse(await _channel
          .invokeMethod<Object?>('displayTimingSnapshot')
          .timeout(const Duration(milliseconds: 450)));
    } catch (_) {
      return const AndroidDisplayTiming();
    }
  }
}

class MobilePlaybackSmoothness {
  const MobilePlaybackSmoothness(this.probe,
      {this.display = const AndroidDisplayTiming()});

  final PlaybackProbe probe;
  final AndroidDisplayTiming display;
  static const properties = [
    'container-fps',
    'estimated-vf-fps',
    'speed',
    'seeking',
    'paused-for-cache',
    'cache-buffering-state',
    'demuxer-cache-duration',
    'decoder-frame-drop-count',
    'frame-drop-count',
    'avsync',
    'audio-delay',
  ];

  static Future<MobilePlaybackSmoothness> read({
    required Future<String?> Function(String) property,
    Future<AndroidDisplayTiming> Function() displayRead =
        AndroidDisplayTiming.read,
  }) async {
    final (timing, entries) = await (
      displayRead(),
      Future.wait(properties
          .map((key) async => MapEntry(key, await property(key) ?? ''))),
    ).wait;
    return MobilePlaybackSmoothness(PlaybackProbe(Map.fromEntries(entries)),
        display: timing);
  }

  int? get delayMs => VideoAudioTiming.milliseconds(probe.read('audio-delay'));
  String get cadence => display.refreshHz == null
      ? '未确认'
      : VideoRefreshMatch.describe(probe, refreshHz: display.refreshHz);

  Map<String, String> rows(MobilePlaybackSmoothness? previous) {
    final counters = VideoStutterSample(probe, previous: previous?.probe);
    final sync = VideoAudioTiming.milliseconds(probe.read('avsync'));
    String drop(String key, int? delta) {
      final total = int.tryParse(probe.read(key) ?? '');
      if (total == null || total < 0) return '未报告';
      return '$total 帧累计 · ${delta == null ? '本次增量未确认' : '本次 +$delta 帧'}';
    }

    String? legalFps(String key) {
      final num = double.tryParse(probe.read(key) ?? '');
      return num != null && num.isFinite && num > 0 && num <= 1000
          ? '${num.toStringAsFixed(3)} fps'
          : null;
    }

    return {
      '视频标称帧率': legalFps('container-fps') ?? '未报告',
      '滤镜输出估算帧率': legalFps('estimated-vf-fps') ?? '未报告',
      ...display.rows,
      '理论刷新节奏': cadence,
      '缓存等待': counters.cacheStatus,
      '前向缓存': probe.number('demuxer-cache-duration', '秒') ?? '未报告',
      '解码丢帧': drop('decoder-frame-drop-count', counters.decoderDrops),
      '渲染丢帧': drop('frame-drop-count', counters.renderDrops),
      '音画同步差（mpv）': sync == null ? '未报告' : VideoAudioTiming.signed(sync),
      '当前文件音频调整':
          delayMs == null ? '未报告' : VideoAudioTiming.adjustment(delayMs!),
    };
  }
}

class MobileSmoothnessPanel extends StatefulWidget {
  const MobileSmoothnessPanel({
    super.key,
    required this.read,
    this.setDelay,
    this.period = const Duration(seconds: 1),
  });

  final Future<MobilePlaybackSmoothness?> Function() read;
  final Future<bool> Function(int)? setDelay;
  final Duration period;

  @override
  State<MobileSmoothnessPanel> createState() => _MobileSmoothnessPanelState();
}

class _MobileSmoothnessPanelState extends State<MobileSmoothnessPanel> {
  Timer? _timer;
  MobilePlaybackSmoothness? _sample, _previous;
  bool _reading = false, _applying = false, _hasRead = false;
  bool _details = false;
  String? _feedback;
  int _revision = 0;
  int? _verifiedDelay;

  @override
  void initState() {
    super.initState();
    unawaited(_poll());
    _timer = Timer.periodic(widget.period, (_) => unawaited(_poll()));
  }

  Future<void> _poll() async {
    if (_reading || _applying || !mounted) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached) {
      return;
    }
    final revision = _revision;
    _reading = true;
    try {
      final next = await widget.read();
      if (!mounted || _applying || revision != _revision) return;
      setState(() {
        _hasRead = true;
        _previous = next == null ? null : _sample;
        _sample = next;
        _verifiedDelay = null;
      });
    } catch (_) {
      if (mounted && !_applying && revision == _revision) {
        setState(() {
          _hasRead = true;
          _previous = null;
          _sample = null;
          _verifiedDelay = null;
        });
      }
    } finally {
      _reading = false;
    }
  }

  Future<void> _apply(int value) async {
    final setDelay = widget.setDelay;
    if (_applying || setDelay == null || value.abs() > VideoAudioTiming.limit) {
      return;
    }
    ++_revision;
    setState(() {
      _applying = true;
      _feedback = null;
    });
    try {
      final result = await setDelay(value);
      if (mounted) {
        setState(() {
          if (result) _verifiedDelay = value;
          _feedback =
              result ? VideoAudioTiming.adjustment(value) : '未确认音频调整已生效';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _feedback = '未能调整当前文件');
    } finally {
      if (mounted) {
        setState(() => _applying = false);
        unawaited(_poll());
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CinemaGlassPalette.of(context);
    final delay = _verifiedDelay ?? _sample?.delayMs;
    final rows = _sample?.rows(_previous);
    return ListView(
      primary: false,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      children: [
        if (!_hasRead)
          const LinearProgressIndicator(minHeight: 2)
        else if (rows == null)
          const Text('当前没有可读取的播放状态')
        else ...[
          _readingRow('视频 / 屏幕', "${rows['视频标称帧率']} / ${rows['安卓报告的当前刷新率']}"),
          _readingRow('缓存等待', rows['缓存等待']!),
          _readingRow('解码丢帧', rows['解码丢帧']!),
          _readingRow('渲染丢帧', rows['渲染丢帧']!),
          _readingRow('音画同步差（mpv）', rows['音画同步差（mpv）']!),
        ],
        if (widget.setDelay != null && delay != null) ...[
          Divider(color: palette.edge, height: 14),
          Text('手动音频调整 · 只对当前文件生效',
              style: TextStyle(fontSize: 12, color: palette.muted)),
          Wrap(
            spacing: 6,
            children: [
              TextButton(
                  onPressed: _applying ||
                          delay - VideoAudioTiming.step <
                              -VideoAudioTiming.limit
                      ? null
                      : () => unawaited(_apply(delay - VideoAudioTiming.step)),
                  child: const Text('提前 25 ms')),
              TextButton(
                  onPressed: _applying || delay == 0
                      ? null
                      : () => unawaited(_apply(0)),
                  child: const Text('重置')),
              TextButton(
                  onPressed: _applying ||
                          delay + VideoAudioTiming.step > VideoAudioTiming.limit
                      ? null
                      : () => unawaited(_apply(delay + VideoAudioTiming.step)),
                  child: const Text('延后 25 ms')),
            ],
          ),
          if (_feedback != null) Text(_feedback!),
        ],
        if (rows != null) ...[
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () => setState(() => _details = !_details),
              icon: Icon(_details ? Icons.expand_less : Icons.expand_more,
                  size: 15),
              label: Text(_details ? '收起读数' : '技术读数'),
            ),
          ),
          if (_details) ...[
            Text('每秒读取。理论刷新节奏不是实际出帧测量；显示模式是否切换由系统决定。',
                style: TextStyle(fontSize: 11, color: palette.muted)),
            for (final entry in rows.entries)
              _readingRow(entry.key, entry.value),
          ],
        ],
      ],
    );
  }

  Widget _readingRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      color: CinemaGlassPalette.of(context).muted)),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 6,
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
}

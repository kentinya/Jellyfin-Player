import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/playback_reporter.dart';
import 'package:jellyfin_universal_player/video_playback_reporting.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'mobile_playback_exit.dart';
import 'mobile_track_button.dart';

// A conservative, untranscoded baseline for the first Android preview.
// Do not reuse the desktop profile's HDR, Dolby Vision, or passthrough claims.
const mobileVideoProfile = <String, Object?>{
  'Name': 'Jellyfin Cinema Android · SDR preview',
  'DirectPlayProfiles': [
    {
      'Type': 'Video',
      'Container': 'mp4,m4v',
      'VideoCodec': 'h264',
      'AudioCodec': 'aac'
    },
  ],
  'CodecProfiles': [
    {
      'Type': 'Video',
      'Codec': 'h264',
      'Conditions': [
        {'Condition': 'Equals', 'Property': 'VideoRangeType', 'Value': 'SDR'},
      ]
    },
  ],
  'TranscodingProfiles': <Object>[],
  'SubtitleProfiles': <Object>[],
};

class MobileVideoPage extends StatefulWidget {
  const MobileVideoPage({super.key, required this.api, required this.item});
  final JellyfinApi api;
  final JellyfinItem item;

  @override
  State<MobileVideoPage> createState() => _MobileVideoPageState();
}

class _MobileVideoPageState extends State<MobileVideoPage>
    with WidgetsBindingObserver {
  late final _player = Player();
  late final _video = VideoController(_player);
  late final _report = VideoPlaybackReporting(
    PlaybackReporter(widget.api),
    onSyncStatus: (_) {},
    canSend: () => widget.api.token != null,
  );
  late final StreamSubscription<String> _errors;
  late final StreamSubscription<bool> _playing;
  PlaybackPlan? _plan;
  Timer? _heartbeat;
  bool _opened = false, _background = false;
  String? _error;
  Future<void>? _exitReport;
  bool get _leaving => _exitReport != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Create the Android video output before loading any media.
    final _ = _video;
    _errors = _player.stream.error.listen((_) {
      if (mounted) {
        setState(() => _error = '无法播放。请先试一段 H.264 / AAC 的 MP4 原片。');
      }
    });
    _playing = _player.stream.playing.listen((playing) {
      if (_leaving) return;
      if (playing && _background) unawaited(_player.pause());
      final plan = _plan;
      if (plan == null || !_opened) return;
      if (playing && !_background) {
        _report.begin(plan,
            position: _position, paused: false, playMethod: 'DirectPlay');
      }
      _report.progress(position: _position, paused: !playing || _background);
    });
    unawaited(_open());
  }

  Duration get _position {
    final position = _player.state.position;
    // The engine may initially report zero while the resume seek is loading.
    if (_player.state.duration <= Duration.zero && position == Duration.zero) {
      return _plan?.item.resumeAt ?? Duration.zero;
    }
    return position;
  }

  Future<void> _open() async {
    try {
      final plans = await widget.api.negotiateSources(
        widget.item,
        directPlayOnly: true,
        deviceProfile: mobileVideoProfile,
      );
      if (!mounted || _leaving) return;
      final plan = plans.firstWhere(
        (p) => p.supportsDirectPlay && p.directUrl != null,
      );
      _plan = plan;
      await _player.open(
        Media(
          plan.directUrl.toString(),
          start: plan.item.resumeAt,
          httpHeaders: widget.api.mediaHeaders,
        ),
        play: !_background,
      );
      if (!mounted || _leaving) return;
      setState(() => _opened = true);
      if (_background) await _player.pause();
      if (!mounted || _leaving) return;
      if (_player.state.playing && !_background) {
        _report.begin(plan,
            position: _position, paused: false, playMethod: 'DirectPlay');
      }
      _heartbeat = PlaybackReporter.heartbeat(() async {
        _report.progress(position: _position, paused: !_player.state.playing);
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = '此版本暂时只能直放 SDR 的 H.264 / AAC MP4，请换个片源试试。');
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _background = true;
      unawaited(_player.pause());
    }
  }

  Future<void> _finish() {
    final previous = _exitReport;
    if (previous != null) return previous;
    _heartbeat?.cancel();
    final plan = _plan;
    final finalPosition = _position;
    return _exitReport = _opened && plan != null
        ? _report.end(plan, position: finalPosition, saveOnExit: true)
        : Future<void>.value();
  }

  Future<void> _leave() {
    final report = _finish();
    unawaited(_player.pause().catchError((Object _) {}));
    return report;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_errors.cancel());
    unawaited(_playing.cancel());
    unawaited(_finish());
    unawaited(_player.dispose());
    super.dispose();
  }

  Widget _trackButton() => MobileTrackButton(
        available: () => _player.state.tracks,
        selected: () => _player.state.track,
        selectAudio: (track) async {
          if (mounted && !_leaving) await _player.setAudioTrack(track);
        },
        selectSubtitle: (track) async {
          if (mounted && !_leaving) await _player.setSubtitleTrack(track);
        },
      );

  @override
  Widget build(BuildContext context) => MobilePlaybackExit(
        finish: _leave,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
              title: Text(widget.item.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [if (_opened && _error == null) _trackButton()]),
          body: SafeArea(
            child: Stack(fit: StackFit.expand, children: [
              MaterialVideoControlsTheme(
                normal: const MaterialVideoControlsThemeData(),
                fullscreen: MaterialVideoControlsThemeData(
                  topButtonBar: [
                    const Spacer(),
                    if (_opened && _error == null) _trackButton(),
                  ],
                ),
                child: Video(
                  controller: _video,
                  fit: BoxFit.contain,
                  controls: MaterialVideoControls,
                ),
              ),
              if (!_opened && _error == null)
                const IgnorePointer(
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_error case final error?)
                ColoredBox(
                  color: Colors.black87,
                  child: Center(
                      child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(error, textAlign: TextAlign.center),
                  )),
                ),
            ]),
          ),
        ),
      );
}

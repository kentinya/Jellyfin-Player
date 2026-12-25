import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'mobile_caption_style.dart';
import 'mobile_media3_diagnostics.dart';
import 'mobile_startup_failure.dart';
import 'mobile_startup_timing.dart';

const mobileDolbyAudioError = '当前音轨无法解码或输出，可尝试切换音轨。';

const _dolbySurfaceType = 'app.jellyfincinema/dolby_surface';

class MobileDolbySurface extends StatelessWidget {
  const MobileDolbySurface({
    super.key,
    required this.onReady,
    this.softwareVideo = false,
    this.verifyHdr10Plus = false,
  });
  final ValueChanged<MethodChannel> onReady;
  final bool softwareVideo;
  final bool verifyHdr10Plus;

  @override
  Widget build(BuildContext context) => PlatformViewLink(
        viewType: _dolbySurfaceType,
        onCreatePlatformView: (params) =>
            PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: _dolbySurfaceType,
          layoutDirection: TextDirection.ltr,
          creationParams: {
            'softwareVideo': softwareVideo,
            'captionStyle': MobileCaptionStyle.native,
            if (verifyHdr10Plus) 'verifyHdr10Plus': true,
          },
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..addOnPlatformViewCreatedListener(
                (id) => onReady(MethodChannel('$_dolbySurfaceType/$id')),
              )
              ..create(),
        surfaceFactory: (_, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        ),
      );
}

enum DolbyStartup {
  ready,
  unsupported,
  videoDecoder,
  noVideoFormat,
  firstFrameTimeout,
  pageLeft,
  surfaceUnavailable,
  notPresented,
  outputUnavailable,
  mediaFormat,
  network,
  sourceRejected,
  audioUnsupported,
  hdrProcessingUnavailable,
}

enum _StartupPhase { input, decode, output }

MobileStartupIssue? media3StartupIssue(DolbyStartup status) => switch (status) {
      DolbyStartup.ready => null,
      DolbyStartup.unsupported => (
          kind: MobileStartupFailure.decoderOrNoFrame,
          message: '起播验收未通过，原因未明。',
        ),
      DolbyStartup.videoDecoder => (
          kind: MobileStartupFailure.decoderOrNoFrame,
          message: '视频轨没有可用解码器，或视频解码器报错。',
        ),
      DolbyStartup.noVideoFormat => (
          kind: MobileStartupFailure.decoderOrNoFrame,
          message: '起播超时，未收到视频输入格式。',
        ),
      DolbyStartup.firstFrameTimeout => (
          kind: MobileStartupFailure.decoderOrNoFrame,
          message: '收到视频输入格式，但未取得首帧。',
        ),
      DolbyStartup.pageLeft => (
          kind: MobileStartupFailure.pageLeft,
          message: '已离开播放页。',
        ),
      DolbyStartup.surfaceUnavailable => (
          kind: MobileStartupFailure.surfaceUnavailable,
          message: '未取得可用的 Android 渲染窗口。',
        ),
      DolbyStartup.notPresented => (
          kind: MobileStartupFailure.notPresented,
          message: '已解码视频帧，GPU 未提交所需画面。',
        ),
      DolbyStartup.outputUnavailable ||
      DolbyStartup.hdrProcessingUnavailable =>
        (
          kind: MobileStartupFailure.outputChainUnavailable,
          message: '无法确认所需的 HDR 显示输出。',
        ),
      DolbyStartup.mediaFormat => (
          kind: MobileStartupFailure.containerInvalid,
          message: '容器或轨道解析失败。',
        ),
      DolbyStartup.network || DolbyStartup.sourceRejected => (
          kind: MobileStartupFailure.readError,
          message: '读取原片失败，请检查服务器连接或登录状态。',
        ),
      DolbyStartup.audioUnsupported => (
          kind: MobileStartupFailure.audioFailed,
          message: '音频播放失败，当前播放器的音频恢复未成功。',
        ),
    };

/// Exposes Media3's live state to the existing playback chrome and Jellyfin
/// reporting, without using the mpv controller for a Dolby-only bitstream.
class MobileDolbyEngine extends PlatformPlayer {
  MobileDolbyEngine(
    this.channel, {
    this.onRecoveryChanged,
    this.hdmiAudio = false,
    this.strictSurface = false,
    this.sdrToHdr = false,
    this.pictureProcessing = false,
    this.originalLocalTracks = false,
    this.expectedTransfer,
    this.onTrackNotice,
  }) : super(configuration: const PlayerConfiguration()) {
    channel.setMethodCallHandler(_event);
  }

  final MethodChannel channel;
  final ValueChanged<bool>? onRecoveryChanged;
  final ValueChanged<String>? onTrackNotice;
  final bool originalLocalTracks;
  final String? expectedTransfer;
  final bool hdmiAudio, strictSurface, sdrToHdr, pictureProcessing;
  String? audioOutputMode;
  String? outputTransfer;
  MobileMedia3Diagnostics diagnostics = const MobileMedia3Diagnostics.empty();
  final _startup = Completer<DolbyStartup>();
  int? _startupBufferedUntil;
  VoidCallback? _updateStartupDeadline;
  bool _closed = false;
  bool dolbyDecoderConfirmed = false;
  bool hdr10BaseConfirmed = false;
  bool hdr10PlusConfirmed = false;
  bool? actualVideoHardware;
  ({
    bool inputFormat,
    bool firstFrame,
    bool? surfaceAvailable,
    bool? pqSubmitted
  }) _observation = (
    inputFormat: false,
    firstFrame: false,
    surfaceAvailable: null,
    pqSubmitted: null
  );
  bool _expectHdr10Base = false;
  bool _expectHdr10Plus = false;
  bool _expectNativeDolby = false;
  bool recovering = false;
  DolbyStartup? terminalFailure;
  Set<String> secondarySubtitleIds = const {};
  String secondarySubtitleId = 'no';
  Future<DolbyStartup> waitForStartup({
    Duration timeout = MobileStartupTiming.frameLimit,
    Duration inputTimeout = MobileStartupTiming.inputIdleLimit,
    bool reportFirstFrameTimeout = false,
  }) async {
    if (_startup.isCompleted) return _startup.future;
    final expired = Completer<DolbyStartup>();
    Timer? timer;
    _StartupPhase? previousStage;
    int? furthestBuffered;
    void updateDeadline() {
      if (_startup.isCompleted || expired.isCompleted) return;
      final stage = _observation.firstFrame
          ? _StartupPhase.output
          : _observation.inputFormat
              ? _StartupPhase.decode
              : _StartupPhase.input;
      final buffered = _startupBufferedUntil;
      final readProgress = stage == _StartupPhase.input &&
          buffered != null &&
          (furthestBuffered == null || buffered > furthestBuffered!);
      if (stage == previousStage && !readProgress) return;
      if (readProgress) furthestBuffered = buffered;
      previousStage = stage;
      timer?.cancel();
      timer = Timer(stage == _StartupPhase.input ? inputTimeout : timeout, () {
        expired.complete(reportFirstFrameTimeout
            ? _startupTimeoutResult()
            : DolbyStartup.unsupported);
      });
    }

    _updateStartupDeadline = updateDeadline;
    updateDeadline();
    try {
      return await Future.any([_startup.future, expired.future]);
    } finally {
      timer?.cancel();
      if (_updateStartupDeadline == updateDeadline) {
        _updateStartupDeadline = null;
      }
    }
  }

  DolbyStartup _startupTimeoutResult() {
    if (_observation.surfaceAvailable == false) {
      return DolbyStartup.surfaceUnavailable;
    }
    if (_observation.firstFrame) {
      if (_expectHdr10Plus && !hdr10PlusConfirmed) {
        return DolbyStartup.outputUnavailable;
      }
      if (sdrToHdr && _observation.pqSubmitted == false) {
        return DolbyStartup.notPresented;
      }
      if (expectedTransfer != null && outputTransfer != expectedTransfer) {
        return DolbyStartup.outputUnavailable;
      }
      return DolbyStartup.unsupported;
    }
    return _observation.inputFormat
        ? DolbyStartup.firstFrameTimeout
        : DolbyStartup.noVideoFormat;
  }

  void abortStartup() => _settle(DolbyStartup.pageLeft);

  void _settle(DolbyStartup result) {
    if (!_startup.isCompleted) _startup.complete(result);
  }

  Future<void> _event(MethodCall call) async {
    if (_closed) return;
    if (call.method == 'localTrackNotice') {
      final message = switch (call.arguments) {
        'audio' => '这条音轨无法本地播放，画面继续原画直放。',
        'subtitle' => '当前字幕无法本地显示，已关闭字幕并保留原画。',
        _ => null,
      };
      if (message != null) onTrackNotice?.call(message);
      return;
    }
    if (call.method == 'failure') {
      final result = switch (call.arguments) {
        'network' => DolbyStartup.network,
        'source' => DolbyStartup.sourceRejected,
        'mediaFormat' => DolbyStartup.mediaFormat,
        'videoDecoder' => DolbyStartup.videoDecoder,
        'surface' => DolbyStartup.surfaceUnavailable,
        'audio' => DolbyStartup.audioUnsupported,
        'hdrProcessing' => DolbyStartup.hdrProcessingUnavailable,
        _ => DolbyStartup.unsupported,
      };
      terminalFailure = result;
      _setRecovering(false);
      if (!_startup.isCompleted) {
        _settle(result);
      } else {
        errorController.add(switch (result) {
          DolbyStartup.network => 'network connection failed',
          DolbyStartup.sourceRejected => 'network source refused (HTTP)',
          DolbyStartup.audioUnsupported => mobileDolbyAudioError,
          DolbyStartup.hdrProcessingUnavailable => '当前设备未能建立 SDR 转 HDR 输出。',
          _ => strictSurface ? 'Android 直出无法继续解码' : 'Dolby Vision 播放器无法继续解码',
        });
      }
    }
    if (call.method != 'state' || call.arguments is! Map) return;
    final data = call.arguments as Map;
    if (data['bufferedMs'] case final int buffered when !_startup.isCompleted) {
      _startupBufferedUntil = (data['position'] as int? ?? 0) + buffered;
    }
    _observation = (
      inputFormat: _observation.inputFormat || data['videoCodec'] is String,
      firstFrame: _observation.firstFrame || data['renderedFirstFrame'] == true,
      surfaceAvailable: data['surfaceAvailable'] as bool?,
      pqSubmitted: data['pqSurfaceSubmitted'] as bool?,
    );
    actualVideoHardware = data['videoHardware'] as bool?;
    final videos = (data['width'] as int? ?? 0, data['height'] as int? ?? 0);
    final params = VideoParams(
      dw: videos.$1,
      dh: videos.$2,
      w: videos.$1,
      h: videos.$2,
    );
    final audio = <AudioTrack>[];
    final subtitle = <SubtitleTrack>[];
    final secondary = <String>{};
    AudioTrack? audioSelected;
    SubtitleTrack? subtitleSelected;
    for (final m in (data['audio'] as List? ?? const []).whereType<Map>()) {
      if (m['id'] is! String) continue;
      final track = AudioTrack(
        m['id'] as String,
        m['title'] as String?,
        m['language'] as String?,
        codec: m['codec'] as String?,
        channelscount: m['channels'] as int?,
        samplerate: m['sampleRate'] as int?,
        bitrate: m['bitrate'] as int?,
      );
      audio.add(track);
      if (m['selected'] == true) audioSelected = track;
    }
    for (final m in (data['text'] as List? ?? const []).whereType<Map>()) {
      if (m['id'] is! String) continue;
      final track = SubtitleTrack(
        m['id'] as String,
        m['title'] as String?,
        m['language'] as String?,
        codec: m['codec'] as String?,
      );
      subtitle.add(track);
      if (m['selected'] == true) subtitleSelected = track;
      if (m['secondaryText'] == true) secondary.add(track.id);
    }
    audioOutputMode = switch (data['audioOutput']) {
      'pcm' => 'PCM',
      'bitstream' => '原码（播放器侧）',
      _ => null,
    };
    secondarySubtitleIds = secondary;
    secondarySubtitleId = data['secondaryTextId'] as String? ?? 'no';
    final before = state;
    _setRecovering(data['recovering'] == true);
    final anchored = data['recoveryPosition'] as int?;
    final pos = Duration(milliseconds: data['position'] as int? ?? 0);
    final length = Duration(milliseconds: data['duration'] as int? ?? 0);
    final video = VideoTrack(
      '1',
      null,
      null,
      codec: data['videoCodec'] as String? ??
          (strictSurface ? null : 'dolby-vision'),
    );
    final tracks = Tracks(video: [video], audio: audio, subtitle: subtitle);
    final selected = Track(
      video: video,
      audio: audioSelected ?? AudioTrack.auto(),
      subtitle: subtitleSelected ?? SubtitleTrack.no(),
    );
    final preservePosition = terminalFailure != null &&
        pos == Duration.zero &&
        length == Duration.zero;
    state = state.copyWith(
      playing: data['playing'] == true,
      completed: !recovering && data['completed'] == true,
      buffering: recovering || data['buffering'] == true,
      position: recovering
          ? (anchored != null
              ? Duration(milliseconds: anchored)
              : before.position)
          : preservePosition
              ? before.position
              : pos,
      duration: (recovering || preservePosition) && length == Duration.zero
          ? before.duration
          : length,
      rate: (data['rate'] as num?)?.toDouble() ?? 1.0,
      videoParams: params,
      track: selected,
      tracks: tracks,
    );
    if (before.videoParams.w != params.w || before.videoParams.h != params.h) {
      videoParamsController.add(params);
    }
    dolbyDecoderConfirmed = data['dolby'] == true;
    hdr10BaseConfirmed = data['hdr10Base'] == true;
    hdr10PlusConfirmed = data['hdr10Plus'] == true;
    outputTransfer = data['outputTransfer'] as String?;
    diagnostics = MobileMedia3Diagnostics.fromState(data);
    playingController.add(state.playing);
    completedController.add(state.completed);
    bufferingController.add(state.buffering);
    positionController.add(state.position);
    durationController.add(state.duration);
    rateController.add(state.rate);
    tracksController.add(tracks);
    trackController.add(selected);

    final firstPicture = _expectHdr10Base
        ? hdr10BaseConfirmed && (!strictSurface || data['surfaceReady'] == true)
        : strictSurface
            ? data['surfaceReady'] == true &&
                (!_expectNativeDolby || dolbyDecoderConfirmed)
            : dolbyDecoderConfirmed;
    if (firstPicture &&
        (!_expectHdr10Plus || hdr10PlusConfirmed) &&
        data['audioReady'] == true &&
        !recovering) {
      _settle(DolbyStartup.ready);
    }
    _updateStartupDeadline?.call();
  }

  void _setRecovering(bool value) {
    if (recovering == value) return;
    recovering = value;
    onRecoveryChanged?.call(value);
  }

  Future<void> _invoke(String method, [Map<String, Object?>? args]) async {
    if (_closed) return;
    await channel.invokeMethod<void>(method, args ?? const {});
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) {
    if (playable is! Media) {
      throw UnsupportedError('Expected one Dolby Vision source.');
    }
    _expectHdr10Base = playable.extras?['hdr10Base'] == true;
    final hdr10PlusCodec = playable.extras?['hdr10PlusCodec'];
    _expectHdr10Plus = hdr10PlusCodec is String;
    _expectNativeDolby =
        playable.extras?['dvProfile'] is int && !_expectHdr10Base;
    return _invoke('open', {
      'uri': playable.uri,
      'headers': playable.httpHeaders ?? const <String, String>{},
      'start': playable.start?.inMilliseconds ?? 0,
      'play': play,
      if (strictSurface) 'strictSurface': true,
      if (originalLocalTracks) 'originalLocalTracks': true,
      if (expectedTransfer != null) 'expectedTransfer': expectedTransfer,
      if (sdrToHdr) 'sdrToHdr': true,
      if (sdrToHdr && pictureProcessing) 'pictureProcessing': true,
      'dvProfile': playable.extras?['dvProfile'],
      if (_expectHdr10Base) 'hdr10Base': true,
      if (_expectHdr10Plus) 'hdr10PlusCodec': hdr10PlusCodec,
      if (playable.extras?['diagnoseVideo'] == true) 'diagnoseVideo': true,
      if (playable.extras?['lanRelay'] == true) 'lanRelay': true,
      if (hdmiAudio) 'hdmiAudio': true,
    });
  }

  Future<void> unmute() => _invoke('unmute');
  Future<void> setForeground(bool value) =>
      _invoke('foreground', {'value': value});

  Future<void> setSecondarySubtitle(String id) =>
      _invoke('secondarySubtitle', {'track': id});

  Future<bool> setExternalSubtitle(
    String text,
    String format, {
    required bool secondary,
  }) =>
      setExternalSubtitleBytes(
        Uint8List.fromList(utf8.encode(text)),
        format,
        secondary: secondary,
      );

  Future<bool> setExternalSubtitleBytes(
    Uint8List bytes,
    String format, {
    required bool secondary,
  }) async {
    if (_closed) return false;
    if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) {
      throw const FormatException('字幕文件无效或超过 2 MB');
    }
    return await channel.invokeMethod<bool>('externalSubtitle', {
          'data': bytes,
          'format': format,
          'secondary': secondary,
        }) ??
        false;
  }

  @override
  Future<void> play() => _invoke('play');
  @override
  Future<void> pause() => _invoke('pause');
  @override
  Future<void> stop() => _invoke('stop');
  @override
  Future<void> playOrPause() => state.playing ? pause() : play();
  @override
  Future<void> seek(Duration duration) =>
      _invoke('seek', {'position': duration.inMilliseconds});
  @override
  Future<void> setRate(double rate) => _invoke('speed', {'value': rate});
  @override
  Future<void> setAudioTrack(AudioTrack track) =>
      _invoke('audio', {'track': track.id});
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) =>
      _invoke('subtitle', {'track': track.id});

  @override
  Future<void> dispose() async {
    if (_closed) return;
    abortStartup();
    _closed = true;
    channel.setMethodCallHandler(null);
    try {
      await channel
          .invokeMethod<void>('shutdown')
          .timeout(const Duration(milliseconds: 450));
    } on Exception catch (error) {
      debugPrint('Media3 shutdown failed: ${error.runtimeType}');
      // The platform view also releases the player on removal.
    } finally {
      await super.dispose();
    }
  }
}

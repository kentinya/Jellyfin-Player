/// Presentation of the negotiated video path. This is not a substitute for
/// Jellyfin's live encoder status: permission to copy is not proof of copy.
enum VideoDelivery {
  directPlay('原画直放'),
  directStream('直串流 · 封装未确认'),
  remux('无损重封装'),
  audioTranscode('仅音频转码'),
  videoTranscode('视频转码'),
  unknownTranscode('服务器转码 · 类型未确认');

  const VideoDelivery(this.label);
  final String label;
}

class LiveVideoDelivery {
  const LiveVideoDelivery(this.mode, this.reasons);

  final VideoDelivery mode;
  final List<String> reasons;

  static LiveVideoDelivery? fromTranscodingInfo(Map<String, dynamic> info) {
    final videoDirect = info['IsVideoDirect'];
    final audioDirect = info['IsAudioDirect'];
    final mode = switch ((videoDirect, audioDirect)) {
      (false, _) => VideoDelivery.videoTranscode,
      (true, false) => VideoDelivery.audioTranscode,
      (true, true) => VideoDelivery.remux,
      _ => null,
    };
    if (mode == null) return null;
    final codes = info['TranscodeReasons'];
    return LiveVideoDelivery(
        mode,
        ServerVideoDelivery.describeReasons(
          codes is List ? codes.whereType<String>() : const <String>[],
        ));
  }
}

class ServerVideoDelivery {
  ServerVideoDelivery(Uri url)
      : _query = {
          for (final key in url.queryParametersAll.keys
              .map((key) => key.toLowerCase())
              .toSet())
            key: [
              for (final entry in url.queryParametersAll.entries)
                if (entry.key.toLowerCase() == key) ...entry.value,
            ],
        };

  final Map<String, List<String>> _query;

  String? _single(String name) {
    final values = _query[name];
    return values?.length == 1 ? values!.single.trim().toLowerCase() : null;
  }

  VideoDelivery classify({required bool requestedVideoEncode}) {
    final video = _single('videocodec');
    final audio = _single('audiocodec');
    final videoCopy = _single('allowvideostreamcopy');
    final audioCopy = _single('allowaudiostreamcopy');
    if (video == 'copy' && videoCopy == 'false') {
      return VideoDelivery.unknownTranscode;
    }
    if (video != 'copy' && (requestedVideoEncode || videoCopy == 'false')) {
      return VideoDelivery.videoTranscode;
    }
    if (video == 'copy') {
      if (audio == 'copy' && audioCopy != 'false') return VideoDelivery.remux;
      if (audio != 'copy' && audioCopy == 'false') {
        return VideoDelivery.audioTranscode;
      }
    }
    return VideoDelivery.unknownTranscode;
  }

  List<String> get reasons =>
      describeReasons(_query['transcodereasons'] ?? const <String>[]);

  List<String> get knownReasons =>
      describeReasons(_query['transcodereasons'] ?? const <String>[],
          knownOnly: true);

  static List<String> describeReasons(Iterable<String> codes,
      {bool knownOnly = false}) {
    return {
      for (final entry in codes)
        for (final code in entry.split(',').map((s) => s.trim()))
          if (_safeReason.hasMatch(code) &&
              code.toLowerCase() != 'none' &&
              code != '0' &&
              (!knownOnly || _labels.containsKey(code.toLowerCase())))
            _labels[code.toLowerCase()] ?? code,
    }.toList(growable: false);
  }

  static final _safeReason = RegExp(r'^[A-Za-z][A-Za-z0-9]{0,63}$');
  static const _labels = <String, String>{
    'containernotsupported': '封装格式不受支持',
    'videocodecnotsupported': '视频编码不受支持',
    'audiocodecnotsupported': '音频编码不受支持',
    'subtitlecodecnotsupported': '字幕格式不受支持',
    'videoprofilenotsupported': '视频编码配置不受支持',
    'videolevelnotsupported': '视频编码级别不受支持',
    'videorangenotsupported': '视频动态范围不受支持',
    'videobitdepthnotsupported': '视频位深不受支持',
    'videoframeratenotsupported': '视频帧率不受支持',
    'videoresolutionnotsupported': '视频分辨率不受支持',
    'audiochannelsnotsupported': '音频声道数不受支持',
    'audiosampleratenotsupported': '音频采样率不受支持',
    'containerbitrateexceedslimit': '媒体码率超过限制',
    'videobitratenotsupported': '视频码率不受支持',
    'audiobitratenotsupported': '音频码率不受支持',
    'directplayerror': '直放失败',
  };
}

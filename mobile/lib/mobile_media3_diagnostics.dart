/// Properties reported by the active Media3 player and its decoder, not by mpv.
class MobileMedia3Diagnostics {
  const MobileMedia3Diagnostics._(this.values);

  const MobileMedia3Diagnostics.empty() : this._(const {});

  final Map<String, String> values;

  factory MobileMedia3Diagnostics.fromState(Map<dynamic, dynamic> state) {
    final decoder = _identifier(state['videoDecoderName']);
    final transfer = switch (state['decoderTransfer']) {
      'pq' => 'PQ',
      'hlg' => 'HLG',
      'sdr' => 'SDR',
      _ => null,
    };
    final standard = switch (state['decoderStandard']) {
      'bt709' => 'BT.709',
      'bt601' => 'BT.601',
      'bt2020' => 'BT.2020',
      _ => null,
    };
    final color = [if (transfer != null) transfer, if (standard != null) standard];
    final drops = _count(state['videoDroppedBuffers']);
    final buffered = _count(state['bufferedMs']);
    final codec = _identifier(state['videoCodec']);
    final frameRate = state['videoFrameRate'];
    final reportedSurface = state['pqSurfaceSubmitted'] == true;
    final nativeDolby = state['dolby'] == true;
    final captionTarget = _count(state['captionTargetNits']);
    final captionRendering = switch (state['captionRendering']) {
      'system' => 'Android 系统字幕样式',
      'hdr' => '已提交 HDR 字幕图层',
      'hdrPq' when captionTarget != null =>
        '已提交 PQ 字幕图层 · $captionTarget 尼特目标',
      'hdrPq' => '已提交 PQ 字幕图层',
      'hdrFallback' => 'HDR 视频 · 普通字幕图层',
      'text' => '普通字幕图层',
      'bitmap' => '图片字幕 · Media3 原样显示',
      'none' => '此刻没有主字幕',
      _ => null,
    };
    final software = state['videoSoftwareMode'] == true && state['videoHardware'] == false;
    final extension = software && (decoder == 'libdav1d' || decoder?.startsWith('libvpx') == true);
    final decoderPath = extension ? 'Media3 软解扩展' : 'Android 系统软解';
    return MobileMedia3Diagnostics._({
      '播放器内核': 'Media3 / ExoPlayer',
      if (decoder != null) '视频解码器': decoder,
      if (software) '视频解码方式': decoderPath,
      if (state['videoHardware'] is bool)
        '当前硬解': state['videoHardware'] == true ? '硬件解码' : '未使用',
      if (codec != null) '视频编码': _videoCodec(codec),
      if (frameRate is num && frameRate.isFinite && frameRate > 0)
        '视频轨帧率': '${frameRate.toStringAsFixed(2)} fps',
      '当前渲染器': reportedSurface ? 'GPU → Android SurfaceView' : 'Android SurfaceView',
      '安卓视频表面': reportedSurface ? '应用提交 BT.2020 PQ（10 位）' :
          nativeDolby ? 'MediaCodec 杜比解码 → SurfaceView' :
          software ? '$decoderPath → SurfaceView' : 'MediaCodec → SurfaceView',
      if (color.isNotEmpty) '解码后色彩（MediaCodec）': color.join(' · '),
      if (captionRendering != null) '当前字幕渲染': captionRendering,
      if (drops != null) '解码视频丢帧': '$drops',
      if (buffered != null) '已缓冲播放时长（Media3）':
          '${(buffered / 1000).toStringAsFixed(1)} 秒',
      '屏幕实际输出': '未回读',
    });
  }

  static int? _count(Object? value) =>
      value is int && value >= 0 ? value : null;

  static String? _identifier(Object? value) => value is String &&
          RegExp(r'^[A-Za-z0-9._+/-]{1,100}$').hasMatch(value)
      ? value
      : null;

  static String _videoCodec(String mime) => switch (mime) {
        'video/avc' => 'H.264',
        'video/hevc' => 'HEVC',
        'video/av01' => 'AV1',
        'video/x-vnd.on2.vp9' => 'VP9',
        'video/x-vnd.on2.vp8' => 'VP8',
        'video/dolby-vision' => 'Dolby Vision',
        _ => mime,
      };
}

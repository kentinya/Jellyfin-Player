# Media3 instantiates this optional renderer by name.
-keep class androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer {
  public <init>(android.os.Handler, androidx.media3.exoplayer.audio.AudioRendererEventListener, androidx.media3.exoplayer.audio.AudioSink);
}

# JNI_OnLoad resolves both classes and registers their native methods by name.
# The decoder also calls this Java buffer growth method directly from C++.
-keep,includedescriptorclasses class androidx.media3.decoder.ffmpeg.FfmpegAudioDecoder {
  native <methods>;
  private java.nio.ByteBuffer growOutputBuffer(androidx.media3.decoder.SimpleDecoderOutputBuffer, int);
}
-keep class androidx.media3.decoder.ffmpeg.FfmpegLibrary {
  native <methods>;
}


# Official decoder extensions are loaded by DefaultRenderersFactory reflection,
# and their JNI implementations access Java fields and methods by name.
-keep class androidx.media3.decoder.av1.** { *; }
-keep class androidx.media3.decoder.vp9.** { *; }
-keep class androidx.media3.decoder.flac.** { *; }
-keep class androidx.media3.decoder.opus.** { *; }
-keep class androidx.media3.decoder.midi.** { *; }
-keep class androidx.media3.decoder.iamf.** { *; }
-keep,includedescriptorclasses class androidx.media3.decoder.DecoderInputBuffer { *; }
-keep,includedescriptorclasses class androidx.media3.decoder.VideoDecoderOutputBuffer { *; }

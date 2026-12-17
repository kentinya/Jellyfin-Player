# Media3 audio-only FFmpeg extension (Android ARM64 preview)

The audio renderer, Java bridge and JNI wrapper are unmodified from
[AndroidX Media3 1.11.1](https://github.com/androidx/media/tree/1.11.1/libraries/decoder_ffmpeg),
under Apache 2.0. No video decoder from the extension is enabled.

The extension links [FFmpeg 6.1.7](https://ffmpeg.org/releases/ffmpeg-6.1.7.tar.xz)
under LGPL 2.1 or later. No GPL or nonfree FFmpeg components are enabled.
The Android build run provides a separate `Jellyfin-Cinema-Media3-Audio-Source`
artifact with the exact source archive, build recipe, and relinkable ARM64 JNI
object. You can modify the FFmpeg source and relink with that object using the
link command in the recipe (Android NDK 28.2.13676358). Local build from this
checkout: `bash mobile/tool/build-media3-audio.sh /path/to/ndk /tmp/jfc-audio-build`.
The produced JNI library is picked up by ordinary Flutter APK builds.

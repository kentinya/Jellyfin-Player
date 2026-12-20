# Android Vidzer preview native components

This ARM64 preview packages the original libmpv and JNI helper from Vidzer's
[full ARM64 JAR](https://github.com/vidzer-app/libmpv-android-video-build/releases/tag/v1.1.11-vidzer.2),
SHA-256 `d1d7be9ef36fdeb8fcf49b27d20567737aa135795230344d3b8230b1fb345a4b`.
No Jellyfin Cinema libmpv or FFmpeg patches are applied to this JAR.
The producer's exact [build recipe and FFmpeg/mpv patches](https://github.com/vidzer-app/libmpv-android-video-build/tree/33c9ecc122e5a730e7eedb32e5b351fb495ba860)
are provided together with the corresponding third-party source bundle, including
libmpv, FFmpeg, libplacebo, their linked dependencies, and the Android helper.
The producer builds libmpv and FFmpeg with GPL components disabled and FFmpeg
version-3 terms enabled; consult the accompanying per-component license texts.
Media3 uses the separate LGPL FFmpeg JNI extension; its corresponding source and
relinkable JNI object are in the same bundle. The application is GPL-3.0-only.

To modify or replace the runtime, follow the producer's pinned build recipe,
substitute your rebuilt ARM64 JAR in `tool/prepare-vidzer-preview.sh`, update its
integrity/version pins for your local build, then build with Flutter/Android
NDK and sign with your own key. The preview uses a separate Android application ID
from the stable app and must not overwrite it. Reverse engineering to debug
modifications to LGPL components is permitted under the applicable licenses.

# Android Vidzer preview native components

This ARM64 preview rebuilds libmpv and its JNI helper from Vidzer's pinned
recipe. The FFmpeg 8.1.3 source receives the upstream `dovi_split` bitstream
filter and its HEVC configuration side-data prerequisite. The mpv patch lets
the compatible base play without waiting for an unused enhancement layer.
A second mpv patch renders first- and second-order Ambisonics Opus as stereo.
The patches and build scripts are provided in the corresponding source archive.
The producer's exact [build recipe and FFmpeg/mpv patches](https://github.com/vidzer-app/libmpv-android-video-build/tree/33c9ecc122e5a730e7eedb32e5b351fb495ba860)
are provided together with the corresponding third-party source bundle, including
libmpv, FFmpeg, libplacebo, their linked dependencies, and the Android helper.
The producer builds libmpv and FFmpeg with GPL components disabled and FFmpeg
version-3 terms enabled; consult the accompanying per-component license texts.
Media3 uses the separate LGPL FFmpeg JNI extension; its corresponding source and
relinkable JNI object are in the same bundle. The application is GPL-3.0-only.

To rebuild the runtime, run `build-vidzer-preview.sh <Android SDK directory>
<corresponding source archive> <staging directory>` on Linux with the tools and
NDK specified by the Android preview workflow. Use the same staging directory
with `prepare-vidzer-preview.sh` before building the application. The preview uses
a separate Android application ID from the stable app. Reverse engineering to debug
modifications to LGPL components is permitted under the applicable licenses.

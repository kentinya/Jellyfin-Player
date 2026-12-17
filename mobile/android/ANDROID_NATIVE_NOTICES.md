# Android native notices / 安卓原生组件声明

The Jellyfin Cinema app source is licensed under GPL-3.0-only. See the
project's LICENSE. These components retain their own licenses:

| Component included in the ARM64 APK | Build identity | License and source |
| --- | --- | --- |
| `libmpv.so` | Media Kit Android video ARM64 v1.1.7 default JAR, used by `media_kit_libs_android_video 1.3.8`; exact APK ELF is SHA-256 `adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1`. | Built with `-Dgpl=false`; its FFmpeg is built with `--disable-gpl --disable-nonfree --enable-version3`. LGPL-3.0-or-later for this build; individual libraries retain their own terms. Source, pinned dependencies, patches and rebuild instructions are in the pinned libmpv source asset listed below. |
| `libmediakitandroidhelper.so` | Same JAR; exact APK ELF SHA-256 `ab55b1d34665dba8fa7a451e82c466ee71b9698e7da6c9a3cb68a7c0ee7610d4`. | MIT; included in the source/notice archives. |
| `libffmpegJNI.so` | Media3 1.11.1 audio wrapper linked to our audio-only FFmpeg 6.1.7, built by `mobile/tool/build-media3-audio.sh`. | Apache-2.0 wrapper; LGPL-2.1-or-later FFmpeg. We provide exact FFmpeg sources, the app’s build recipe, JNI wrapper sources and a linkable JNI wrapper object together. |

- Media Kit [original binary](https://github.com/media-kit/libmpv-android-video-build/releases/download/v1.1.7/default-arm64-v8a.jar) and [matching source and notice archives](https://github.com/immuch360/libmpv-builds/releases/tag/libmpv-android-20261112-1). The source mirror provides the exact original JAR; SHA-256 `4363dfa5d3d415b91c1f16f6fb90c3fe59a77dfd3f9b824d2b24b492d6b09df9`.
- An official paired GitHub Release uses the file `Jellyfin-Cinema-<version>-Android-ARM64-Native-Source.tar.gz` next to the executable APK. It includes the source and notice archives above, the Media3 audio kit, and their SHA-256 list. The Release tag is the application source. An Actions artifact alone is not the permanent source distribution.
- To use a modified Media Kit libmpv, rebuild the pinned ARM64 libraries from the source archive, use a local copy of the Media Kit Android plugin with a Flutter dependency override, and point that copy's Gradle input at the rebuilt ARM64 JAR. To use modified Media3 FFmpeg, rerun `mobile/tool/build-media3-audio.sh` with the modified FFmpeg source and relink with `ffmpeg_jni.o` using the documented NDK flags. Rebuild and sign a local APK with your own key. Android does not allow an APK signed by a different key to replace an installed production copy; test in a separate profile or use a distinct application ID. You may reverse engineer the combined work as needed to debug modifications to its LGPL components. The project does not provide production signing keys.
- Flutter-generated dependency notices are included in the APK as `assets/flutter_assets/NOTICES.Z`.

标准包不会把历史预览 ZIP 当作长期源码来源。请用对应版本的 Release 里随 APK
提供的原生组件源码包和校验文件。自行修改、重签的 APK 不能直接覆盖不同签名的已安装版本。

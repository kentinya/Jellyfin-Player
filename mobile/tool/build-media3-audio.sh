#!/usr/bin/env bash
# Build the pinned Media3 FFmpeg audio extension for the ARM64 preview.
# Requires a Linux x86_64 host, Android NDK r27d, curl, xz, and make.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ndk="${1:?Pass the Android NDK directory}"
work="${2:?Pass a disposable build directory}"
mkdir -p "$work"
work="$(cd "$work" && pwd)"
tools="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
cc="$tools/aarch64-linux-android23-clang"
cxx="$tools/aarch64-linux-android23-clang++"
test -x "$cc"

version=6.1.7
archive="ffmpeg-$version.tar.xz"
cd "$work"
if [[ ! -f "$archive" ]]; then
  curl --fail --show-error --silent --location --retry 3 \
    "https://ffmpeg.org/releases/$archive" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "bda602e66efa78163a8c6d3280b984f75e680d6fe4d521761fa8d72c816e2e08  $archive" | sha256sum --check
tar -xJf "$archive"
mkdir -p ffmpeg-android
cd ffmpeg-android
source="$work/ffmpeg-$version"
"$source/configure" \
  --target-os=android --arch=aarch64 --cpu=armv8-a --enable-cross-compile \
  --cc="$cc" --cxx="$cxx" --ar="$tools/llvm-ar" --nm="$tools/llvm-nm" \
  --ranlib="$tools/llvm-ranlib" --strip="$tools/llvm-strip" \
  --disable-autodetect --disable-network --disable-everything \
  --disable-programs --disable-doc --disable-avdevice --disable-avformat \
  --disable-avfilter --disable-swscale --disable-postproc \
  --enable-static --disable-shared --enable-pic --enable-swresample \
  --enable-decoder=aac,ac3,eac3,truehd,dca,flac,alac,opus,vorbis,mp3,pcm_mulaw,pcm_alaw,amrnb,amrwb
make -j"${JOBS:-$(nproc)}" libavcodec/libavcodec.a libavutil/libavutil.a libswresample/libswresample.a

# Save the linkable wrapper object for recipients who modify/relink FFmpeg.
out="$work/corresponding-source"
mkdir -p "$out" "$root/build/media3-audio/jniLibs/arm64-v8a" "$root/build/media3-audio/assets/licenses"
"$cxx" -std=c++11 -O2 -fPIC -fvisibility=hidden -fvisibility-inlines-hidden \
  -I"$source" -I"$PWD" -c "$root/android/media3-audio/ffmpeg_jni.cc" -o "$out/ffmpeg_jni.o"
"$cxx" -shared -static-libstdc++ -Wl,--exclude-libs,ALL,-Bsymbolic,-z,max-page-size=16384,-z,defs \
  -Wl,-soname,libffmpegJNI.so -o "$root/build/media3-audio/jniLibs/arm64-v8a/libffmpegJNI.so" \
  "$out/ffmpeg_jni.o" -Wl,--start-group libswresample/libswresample.a libavcodec/libavcodec.a \
  libavutil/libavutil.a -Wl,--end-group -llog -landroid -lm
"$tools/llvm-strip" --strip-unneeded "$root/build/media3-audio/jniLibs/arm64-v8a/libffmpegJNI.so"

cp "$source/COPYING.LGPLv2.1" "$root/build/media3-audio/assets/licenses/ffmpeg-LGPL-2.1.txt"
cp "$root/android/media3-audio/APACHE-2.0.txt" "$root/build/media3-audio/assets/licenses/media3-audio-Apache-2.0.txt"
cp "$root/android/media3-audio/README.md" "$root/build/media3-audio/assets/licenses/media3-audio-notice.md"
cp "$work/$archive" "$source/COPYING.LGPLv2.1" "$out/"
cp "$root/android/media3-audio/"{ffmpeg_jni.cc,APACHE-2.0.txt,README.md} "$out/"
cp "$root/tool/build-media3-audio.sh" "$out/"
cp -R "$root/android/app/src/main/java/androidx/media3/decoder/ffmpeg" "$out/java"

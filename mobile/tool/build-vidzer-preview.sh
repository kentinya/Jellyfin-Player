#!/usr/bin/env bash
# Rebuild Vidzer's ARM64 runtime from the same sources published with the APK.
set -euo pipefail
sdk="$(realpath "${1:?Android SDK directory}")"
source_archive="$(realpath "${2:?corresponding source archive}")"
stage="$(realpath -m "${3:?runner staging directory}")"
mkdir -p "$stage"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
tar -xzf "$source_archive" -C "$work"
sources="$work/native-sources"
mkdir "$work/producer"
tar -xf "$sources/vidzer-build.tar.gz" -C "$work/producer" --strip-components=1
cd "$work/producer/buildscripts"

# Use the producer's recipe, with the exact linked dependency trees in the
# archive. Apply its Android patches before the local FFmpeg backport.
mkdir -p deps/{mpv,mbedtls,media-kit-android-helper} sdk
ln -s "$sdk" sdk/android-sdk-linux
tar -xf "$sources/mpv.tar.gz" -C deps/mpv --strip-components=1
tar -xf "$sources/mbedtls-3.6.8.tar.bz2" -C deps/mbedtls --strip-components=1
tar -xf "$sources/media-kit-android-helper.tar.gz" -C deps/media-kit-android-helper --strip-components=1
for dependency in ffmpeg libplacebo dav1d libxml2 libass fribidi harfbuzz freetype; do
  mv "$sources/$dependency" "deps/$dependency"
done
for dependency in ffmpeg mpv; do
  for patch in "$PWD/patches/$dependency/"*.patch; do
    (cd "deps/$dependency" && git apply "$patch")
  done
done
(cd deps/ffmpeg && git apply "$work/ffmpeg-8.1-dovi-split.patch")
(cd deps/mpv && git apply "$work/mpv-compatible-dolby-base.patch" \
  "$work/mpv-opus-ambisonics-stereo.patch" \
  "$work/mpv-opensles-playhead-drain.patch")
cp flavors/full.sh scripts/ffmpeg.sh
bash build.sh --arch arm64 mpv

toolchain="$sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin"
native="$work/jar/lib/arm64-v8a"
mkdir -p "$native"
cp prefix/arm64-v8a/lib/libmpv.so "$native/"
"$toolchain/llvm-nm" --defined-only "$native/libmpv.so" > "$work/mpv-symbols"
for symbol in ff_dovi_split_bsf ff_truehd_decoder mp_dovi_split_dispatch mp_enhancement_pair_create; do
  if ! grep -Eq " [[:alnum:]] ${symbol}$" "$work/mpv-symbols"; then
    echo "Rebuilt libmpv is missing required symbol: $symbol" >&2
    exit 1
  fi
  printf 'Verified libmpv symbol: %s\n' "$symbol"
done
"$toolchain/aarch64-linux-android21-clang++" -shared -fPIC -O2 -static-libstdc++ \
  -Wl,-z,max-page-size=16384 -Wl,--build-id=none \
  deps/media-kit-android-helper/app/src/main/cpp/native-lib.cpp \
  -llog -landroid -o "$native/libmediakitandroidhelper.so"
"$toolchain/llvm-strip" --strip-all "$native/"*.so
find "$work/jar" -exec touch -h -t 198001010000 {} +
(cd "$work/jar" && zip -X -q -r "$work/arm64.jar" lib)
mv "$work/arm64.jar" "$stage/arm64.jar"

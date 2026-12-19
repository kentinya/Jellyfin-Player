#!/usr/bin/env bash
# Build the software decoder extensions from the matching AndroidX Media3 tag.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
ndk="$(realpath "${1:?NDK directory}")"
work="$(realpath -m "${2:?temporary native source directory}")"
out="$root/build/media3-extensions"
mkdir -p "$work"/src "$work"/bin "$out"/{java,jniLibs/arm64-v8a,jars,assets/licenses/Media3}
java="$out/java/androidx/media3/decoder"
lib="$out/jniLibs/arm64-v8a"
notices="$out/assets/licenses/Media3"
mkdir -p "$java"
versions="$work/REVISIONS.txt"
: > "$versions"
clone_pinned() {
  local dest="$1" repo="$2" ref="$3" hash="$4"
  git clone -q --depth 1 --branch "$ref" "https://github.com/$repo.git" "$dest"
  test "$(git -C "$dest" rev-parse HEAD)" = "$hash"
  printf '%s %s\n' "$repo" "$hash" >> "$versions"
}
copy_notices() {
  local source="$1" name="$2"
  mkdir -p "$notices/$name"
  find "$source" -maxdepth 1 -type f \
    \( -iname 'copying*' -o -iname 'licen[cs]e*' -o -iname 'patents*' \
       -o -iname 'notice*' -o -iname 'authors*' \) -exec cp -t "$notices/$name" {} +
}
cmake_jni() {
  local src="$1" target="$2"
  shift 2
  cmake -S "$src" -B "$work/$target" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-23 -DANDROID_STL=c++_static \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_SHARED_LINKER_FLAGS=-Wl,-z,max-page-size=16384 "$@"
  cmake --build "$work/$target" --target "$target" --parallel 4
  cp "$work/$target/lib$target.so" "$lib/"
}
media="$work/src/media3"
clone_pinned "$media" androidx/media 1.12.0-rc01 96802c557266dd026e0fb36e0dc4e8b169b13b36
copy_notices "$media" AndroidX
for extension in av1 vp9 flac opus midi iamf; do
  cp -R "$media/libraries/decoder_$extension/src/main/java/androidx/media3/decoder/$extension" "$java/"
done
cp "$media/libraries/decoder_midi/src/main/assets/sonivox_wave_data.dat" "$out/assets/"
# dav1d and libvpx are the official video extensions on this tag.
a="$media/libraries/decoder_av1/src/main"
clone_pinned "$a/jni/cpu_features" google/cpu_features v0.9.0 ba4bffa86cbb5456bdb34426ad22b9551278e2c0
# cpu_features 0.9.0 checks only __ARM_NEON__, but AArch64 Clang
# advertises __ARM_NEON. Keep the upstream ARMv7 runtime check intact.
neon_header="$a/jni/cpu_features/include/cpu_features_macros.h"
clang="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android23-clang++"
neon_macros() {
  "$clang" -E -dM -x c++ -include "$neon_header" /dev/null
}
before="$(neon_macros)"
grep -qx '#define __ARM_NEON 1' <<< "$before"
grep -qx '#define CPU_FEATURES_COMPILED_ANY_ARM_NEON 0' <<< "$before"
grep -Fxq '#if defined(__ARM_NEON__)' "$neon_header"
sed -i 's/^#if defined(__ARM_NEON__)$/#if defined(__ARM_NEON) || defined(__ARM_NEON__)/' "$neon_header"
after="$(neon_macros)"
grep -qx '#define CPU_FEATURES_COMPILED_ANY_ARM_NEON 1' <<< "$after"
printf '%s\n' 'Media3 dav1d: ARM64 Clang NEON detection verified (0 -> 1).'
clone_pinned "$a/jni/dav1d" videolan/dav1d 1.5.4 54706fc6bc0cdecab7e9593974a4039cc038fca7
cp "$a/jni/build_dav1d.sh" "$a/jni/build_dav1d_arm64.sh"
sed -i 's/^for android_abi in .*; do$/for android_abi in arm64-v8a; do/' "$a/jni/build_dav1d_arm64.sh"
(cd "$a/jni"; bash ./build_dav1d_arm64.sh "$a" "$ndk" linux-x86_64)
# Media3 Surface's 8-bit output is YV12. Preserve full-frame chroma
# for AV1 I422/I444 by subsampling, rather than copying a corner.
cp "$root/tool/media3_dav1d_chroma.h" "$a/jni/"
python3 - "$a/jni/dav1d_jni.cc" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
src = path.read_text()
include = '#include "dav1d/picture.h"'
assert src.count(include) == 1
src = src.replace(include, include + '\n#include "media3_dav1d_chroma.h"')
start = src.index('void RenderFrame8Bit(')
anchor = '  } else {\n    // V plane\n'
at = src.index(anchor, start)
assert at < src.index('}  // namespace', start)
branch = """  } else if (dav1d_picture->p.layout == DAV1D_PIXEL_LAYOUT_I422 ||
             dav1d_picture->p.layout == DAV1D_PIXEL_LAYOUT_I444) {
    const bool full_width = dav1d_picture->p.layout == DAV1D_PIXEL_LAYOUT_I444;
    cinema::ChromaTo420(
        reinterpret_cast<const uint8_t*>(dav1d_picture->data[kPlaneV]),
        dav1d_picture->stride[kPlaneU], v_dest_ptr, native_window_buffer_uv_stride,
        y_copy_width, y_copy_height, full_width);
    cinema::ChromaTo420(
        reinterpret_cast<const uint8_t*>(dav1d_picture->data[kPlaneU]),
        dav1d_picture->stride[kPlaneU], u_dest_ptr, native_window_buffer_uv_stride,
        y_copy_width, y_copy_height, full_width);
"""
path.write_text(src[:at] + branch + src[at:])
PY
c++ -std=c++17 -Wall -Wextra -Werror "$root/tool/media3_dav1d_chroma_test.cc" \
  -o "$work/bin/media3_dav1d_chroma_test"
"$work/bin/media3_dav1d_chroma_test"
cmake_jni "$a/jni" dav1dJNI
copy_notices "$a/jni/cpu_features" cpu_features
copy_notices "$a/jni/dav1d" dav1d
v="$media/libraries/decoder_vp9/src/main"
clone_pinned "$v/jni/libvpx" webmproject/libvpx v1.15.2 d168454ecd099805c675d4a98c66f4891373302a
# Upstream's relative include assumes ndk-build is run from the JNI folder.
sed -i 's@^include libvpx.mk$@include $(WORKING_DIR)/libvpx.mk@' "$v/jni/Android.mk"
(cd "$v/jni"
  CC=clang CXX=clang++ bash ./generate_libvpx_android_configs.sh
  "$ndk/ndk-build" -j4 APP_ABI=arm64-v8a NDK_PROJECT_PATH="$v" \
    APP_BUILD_SCRIPT="$v/jni/Android.mk" NDK_APPLICATION_MK="$v/jni/Application.mk" \
    NDK_LIBS_OUT="$work/vpx-lib" NDK_OUT="$work/vpx-obj"
)
cp "$work/vpx-lib/arm64-v8a/"{libvpx.so,libvpxV2JNI.so} "$lib/"
copy_notices "$v/jni/libvpx" libvpx
f="$media/libraries/decoder_flac/src/main"
clone_pinned "$f/jni/libflac" xiph/flac 1.5.0 1507800de4b70e21be71f38caa0d9079d0bc6e45
cmake_jni "$f/jni" flacJNI -DBUILD_SHARED_LIBS=OFF -DBUILD_CXXLIBS=OFF \
  -DBUILD_PROGRAMS=OFF -DBUILD_DOCS=OFF -DINSTALL_MANPAGES=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DWITH_OGG=OFF
copy_notices "$f/jni/libflac" FLAC
o="$media/libraries/decoder_opus/src/main"
clone_pinned "$o/jni/libopus" xiph/opus v1.6.1 22244de5a79bd1d6d623c32e72bf1954b56235be
cmake_jni "$o/jni" opusV2JNI
copy_notices "$o/jni/libopus" Opus
clone_pinned "$work/src/jsyn" philburk/jsyn v17.2.0 3f6b44b853bccc0d2e3027104d575fcc5ccb6d4e
curl -fsSL --retry 3 https://github.com/philburk/jsyn/releases/download/v17.2.0/jsyn-17.2.0.jar -o "$out/jars/jsyn-17.2.0.jar"
echo "9a0945d94af0c1838a8183b797ac6ef00cf7b73aec29f20b14d4fd447e1f1f9c  $out/jars/jsyn-17.2.0.jar" | sha256sum --check
copy_notices "$work/src/jsyn" JSyn

i="$media/libraries/decoder_iamf/src/main"
iamf="$i/jni/iamf_tools"
iamf_sha=e552e7d6d8b55530d201fd2764ca7e12d2c66cd6
git init -q "$iamf"
git -C "$iamf" fetch -q --depth 1 https://github.com/AOMediaCodec/iamf-tools.git "$iamf_sha"
git -C "$iamf" checkout -q --detach FETCH_HEAD
test "$(git -C "$iamf" rev-parse HEAD)" = "$iamf_sha"
printf 'AOMediaCodec/iamf-tools %s\n' "$iamf_sha" >> "$versions"
curl -fsSL --retry 3 https://github.com/bazelbuild/bazelisk/releases/download/v1.27.0/bazelisk-linux-amd64 -o "$work/bin/bazelisk"
echo "e1508323f347ad1465a887bc5d2bfb91cffc232d11e8e997b623227c6b32fb76  $work/bin/bazelisk" | sha256sum --check
chmod +x "$work/bin/bazelisk"
(cd "$iamf"; ANDROID_NDK_HOME="$ndk" "$work/bin/bazelisk" --max_idle_secs=5 build \
    --jobs=4 --experimental_cc_static_library --copt=-femulated-tls \
    --config=android_arm64 --compilation_mode=opt --copt=-fvisibility=hidden \
    --copt=-fno-exceptions --copt=-fno-rtti \
    //iamf/include/iamf_tools:iamf_decoder_static)
mkdir -p "$i/jni/nativelib/arm64-v8a"
cp "$iamf/bazel-bin/iamf/include/iamf_tools/libiamf_decoder_static.a" "$i/jni/nativelib/arm64-v8a/"
cmake_jni "$i/jni" iamfJNI
copy_notices "$iamf" IAMF
# Preserve producer pins, installable notices and exact source archives together.
bundle="$work/source-bundle"
mkdir -p "$bundle" "$root/build/android-release"
cp "$versions" "$bundle/"
cp "$root/tool/"{build-media3-extensions.sh,media3_dav1d_chroma.h,media3_dav1d_chroma_test.cc} "$bundle/"
for x in "$media" "$a/jni/cpu_features" "$a/jni/dav1d" "$v/jni/libvpx" \
         "$f/jni/libflac" "$o/jni/libopus" "$work/src/jsyn" "$iamf"; do
  git -C "$x" archive --format=tar.gz --prefix="$(basename "$x")/" \
    -o "$bundle/$(basename "$x").tar.gz" HEAD
done
cp -R "$notices" "$bundle/licenses"
tar -czf "$root/build/android-release/Jellyfin-Cinema-1.1.0-Media3-Extensions-Source.tar.gz" -C "$bundle" .

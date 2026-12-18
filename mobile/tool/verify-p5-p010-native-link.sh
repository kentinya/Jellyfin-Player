#!/usr/bin/env bash
# Verify the linked runtime; optionally stage the exact binary and its source.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
output=""
if [[ -n "${1:-}" ]]; then
  output="$(realpath -m "$1")"
  mkdir -p "$output"
fi
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
tc="$sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
curl -fsSL --retry 2 https://codeload.github.com/vidzer-app/libmpv-android-video-build/tar.gz/33c9ecc122e5a730e7eedb32e5b351fb495ba860 -o vidzer.tar.gz
echo '52fd5ff37437c679b11822e55148080ad611a02b47810dac782c07125ef5c279  vidzer.tar.gz' | sha256sum -c
tar xf vidzer.tar.gz --strip-components=1
cd buildscripts
mkdir sdk
ln -s "$sdk" sdk/android-sdk-linux
# These optional encoder/packaging sources are not linked by the LGPL full flavor.
sed -i -E '/^\[ ! -d (libogg|libvorbis|libvpx|libx264|fftools_ffi|media_kit) \]/d' include/download-deps.sh
bash include/download-deps.sh
bash patch.sh
git -C deps/ffmpeg apply --check "$root/mobile/tool/patches/mediacodec-hevc-p010-request.patch"
git -C deps/ffmpeg apply "$root/mobile/tool/patches/mediacodec-hevc-p010-request.patch"
cp flavors/full.sh scripts/ffmpeg.sh
if [[ -n "$output" ]]; then
  tar --exclude-vcs -C deps -czf "$output/linked-sources.tar.gz"     mpv ffmpeg libplacebo mbedtls dav1d libxml2 libass freetype fribidi harfbuzz
  cp "$work/vidzer.tar.gz" "$output/producer-recipe.tar.gz"
  (
    for name in mpv ffmpeg libplacebo dav1d libxml2 libass freetype fribidi harfbuzz; do
      printf '%s %s\n' "$name" "$(git -C "deps/$name" rev-parse HEAD)"
      git -C "deps/$name" submodule status --recursive
    done
  ) > "$output/linked-revisions.txt"
fi
export cores=4
bash build.sh --arch arm64 mpv
lib=prefix/arm64-v8a/lib/libmpv.so
test -s "$lib"
"$tc/llvm-readelf" -h "$lib" > elf.txt
grep -E 'Machine:[[:space:]]+AArch64' elf.txt
"$tc/llvm-nm" -D --defined-only "$lib" > symbols.txt
for symbol in mpv_client_api_version mpv_create mpv_initialize mpv_set_option_string mpv_destroy; do
  grep -E "[[:space:]]${symbol}(@@[^[:space:]]+)?$" symbols.txt
done
"$tc/llvm-readelf" -lW "$lib" > segments.txt
awk '$1 == "LOAD" {n++; if ($NF !~ /^0x(4000|8000|[1-9a-f][0-9a-f]{4,})$/) exit 1} END {if (!n) exit 1}' segments.txt
strings "$lib" > strings.txt
grep -F 'Cinema P5: requesting HEVC P010 output' strings.txt
if [[ -n "$output" ]]; then
  "$tc/llvm-strip" --strip-all -o "$output/libmpv.so" "$lib"
  LC_ALL=C grep -aFq 'Cinema P5: requesting HEVC P010 output' "$output/libmpv.so"
  # A shallow pinned upstream checkout may name this build 0.42.0-UNKNOWN.
  # Read the exact string used by mpv-version from the very binary we stage.
  strings "$output/libmpv.so" > "$work/runtime-strings.txt"
  grep -Ex 'mpv v?0[.]42[.]0[-.[:alnum:]]*' "$work/runtime-strings.txt" |
    LC_ALL=C sort -u > "$output/mpv-version.txt"
  test "$(wc -l < "$output/mpv-version.txt")" -eq 1
  cat "$output/mpv-version.txt"
  (cd "$output" && sha256sum libmpv.so > libmpv.sha256)
fi
sha256sum "$lib"

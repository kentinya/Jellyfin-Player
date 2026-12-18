#!/usr/bin/env bash
# Corresponding source from the exact producer recipe and dependency versions.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
input="$(realpath "${1:?Media3 corresponding source directory}")"
out="$(realpath -m "${2:?source archive output}")"
assets="$(realpath -m "${3:?license assets destination}")"
linked="${4:-}"
if [[ -n "$linked" ]]; then linked="$(realpath "$linked")"; fi
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir -p native-sources media3 "$assets"
download() {
  curl -fsSL --retry 2 --max-time 150 "$1" -o "$2"
}
clone_tag() {
  local name="$1" url="$2" tag="$3"
  shift 3
  git clone -q --depth 1 --branch "$tag" "$@" "$url" "native-sources/$name"
  printf '%s %s %s\n' "$name" "$url" "$(git -C "native-sources/$name" rev-parse HEAD)" >> revisions.txt
  git -C "native-sources/$name" submodule status --recursive >> revisions.txt
  find "native-sources/$name" -name .git -prune -exec rm -rf {} +
}
fetch_commit() {
  local name="$1" repo="$2" revision="$3"
  download "https://codeload.github.com/$repo/tar.gz/$revision" "native-sources/$name.tar.gz"
  printf '%s https://github.com/%s %s\n' "$name" "$repo" "$revision" >> revisions.txt
}
if [[ -n "$linked" ]]; then
  tar -xf "$linked/linked-sources.tar.gz" -C native-sources
  cp "$linked/producer-recipe.tar.gz" native-sources/vidzer-build.tar.gz
  cp "$linked/linked-revisions.txt" revisions.txt
  cp "$linked/libmpv.sha256" "$linked/mpv-version.txt" .
  cp "$root/tool/patches/mediacodec-hevc-p010-request.patch" .
  cp "$root/tool/verify-p5-p010-native-link.sh" .
  fetch_commit media-kit-android-helper media-kit/media-kit-android-helper 42054e5d479f39ccbb0ae604862e2bcaf59b74c2
else
  fetch_commit vidzer-build vidzer-app/libmpv-android-video-build 33c9ecc122e5a730e7eedb32e5b351fb495ba860
  fetch_commit mpv mpv-player/mpv 35efcf53d59470b3941e61a50c8a3133035a093d
  fetch_commit media-kit-android-helper media-kit/media-kit-android-helper 42054e5d479f39ccbb0ae604862e2bcaf59b74c2
  clone_tag libplacebo https://github.com/haasn/libplacebo.git v7.387.0 --recursive --shallow-submodules
  clone_tag ffmpeg https://github.com/FFmpeg/FFmpeg.git n8.1.3
  clone_tag libass https://github.com/libass/libass.git 0.17.1
  clone_tag fribidi https://github.com/fribidi/fribidi.git v1.0.12
  clone_tag harfbuzz https://github.com/harfbuzz/harfbuzz.git 7.2.0
  clone_tag freetype https://gitlab.freedesktop.org/freetype/freetype.git VER-2-13-0
  clone_tag dav1d https://code.videolan.org/videolan/dav1d.git 1.2.0
  clone_tag libxml2 https://gitlab.gnome.org/GNOME/libxml2.git v2.10.3 --recursive
  download https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-3.6.8/mbedtls-3.6.8.tar.bz2 native-sources/mbedtls-3.6.8.tar.bz2
fi
mkdir license-scan
if [[ -n "$linked" ]]; then
  # The linked snapshot already contains unpacked mpv and mbedtls, and
  # the mbedtls source directory is named mbedtls (not mbedtls-3.6.8).
  license_archives=(media-kit-android-helper)
else
  license_archives=(mpv media-kit-android-helper mbedtls-3.6.8)
fi
for name in "${license_archives[@]}"; do
  archive="$(find native-sources -maxdepth 1 -name "$name.tar.*" -print -quit)"
  test -s "$archive" || { echo "Missing corresponding archive for $name" >&2; exit 1; }
  mkdir "license-scan/$name"
  tar -xf "$archive" \
      -C "license-scan/$name" --strip-components=1
done
mkdir -p "$assets/P5"
for source in native-sources/*/ license-scan/*/; do
  dest="$assets/P5/$(basename "$source")"
  mkdir -p "$dest"
  find "$source" -maxdepth 1 -type f \
    \( -iname 'copying*' -o -iname 'licen[cs]e*' -o -iname 'copyright*' -o -iname 'notice*' \) \
    -exec cp -t "$dest" {} +
done
rm -rf license-scan
test -s "$input/ffmpeg_jni.o" && test -s "$input/ffmpeg-6.1.7.tar.xz"
cp -R "$input/." media3/
cp "$root/../LICENSE" "$root/android/ANDROID_P5_PREVIEW_NOTICES.md" .
cp "$root/tool/"{prepare-p5-preview,stage-p5-preview-source}.sh .
cp "$root/android/ANDROID_P5_PREVIEW_NOTICES.md" "$assets/Android-Native-Notices.md"
cp "$root/../LICENSE" "$assets/Jellyfin-Cinema-GPL-3.0.txt"
find . -type f ! -name SOURCE-SHA256SUMS.txt -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SOURCE-SHA256SUMS.txt
mkdir -p "$(dirname "$out")"
tar -czf "$out" -- .

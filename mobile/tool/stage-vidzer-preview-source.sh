#!/usr/bin/env bash
# Corresponding source from the exact producer recipe and dependency versions.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
input="$(realpath "${1:?Media3 FFmpeg corresponding source directory}")"
extensions="$(realpath "${2:?Media3 decoder extension source bundle}")"
out="$(realpath -m "${3:?source archive output}")"
assets="$(realpath -m "${4:?license assets destination}")"
work="$(mktemp -d)"
clone_root="$(mktemp -d)"
trap 'rm -rf -- "$work" "$clone_root"' EXIT
cd "$work"
mkdir -p native-sources media3 media3-extensions "$assets"
download() {
  curl -fsSL --retry 2 --max-time 150 "$1" -o "$2"
}
clone_tag() {
  local name="$1" url="$2" tag="$3"
  shift 3
  local checkout="${clone_root}/$name" dest="native-sources/$name" submodules
  git -c maintenance.auto=false clone -q --depth 1 --branch "$tag" "$@" "$url" "$checkout"
  printf '%s %s %s\n' "$name" "$url" "$(git -C "$checkout" rev-parse HEAD)" >> revisions.txt
  submodules="$(git -C "$checkout" submodule status --recursive)"
  if grep -q '^-' <<<"$submodules"; then
    # Some exact producer tags declare submodules even when the clone recipe
    # did not initialize them. Copy the declared revisions, not empty paths.
    git -C "$checkout" -c maintenance.auto=false submodule update --init --recursive --depth 1
    submodules="$(git -C "$checkout" submodule status --recursive)"
  fi
  if grep -Eq '^[+U-]' <<<"$submodules"; then
    echo "Corresponding source has a missing or mismatched submodule: $name" >&2
    return 1
  fi
  if [[ -n "$submodules" ]]; then printf '%s\n' "$submodules" >> revisions.txt; fi
  mkdir -p "$dest"
  # Copy the complete checked-out tree, including submodule files, without
  # copying Git's internal metadata or deleting it while Git may be active.
  tar -C "$checkout" --exclude='.git' --exclude='*/.git' -cf - . |
    tar -C "$dest" -xf -
  test -z "$(find "$dest" -name .git -print -quit)"
}
fetch_commit() {
  local name="$1" repo="$2" revision="$3"
  download "https://codeload.github.com/$repo/tar.gz/$revision" "native-sources/$name.tar.gz"
  printf '%s https://github.com/%s %s\n' "$name" "$repo" "$revision" >> revisions.txt
}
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
mkdir license-scan
license_archives=(mpv media-kit-android-helper mbedtls-3.6.8)
for name in "${license_archives[@]}"; do
  archive="$(find native-sources -maxdepth 1 -name "$name.tar.*" -print -quit)"
  test -s "$archive" || { echo "Missing corresponding archive for $name" >&2; exit 1; }
  mkdir "license-scan/$name"
  tar -xf "$archive" \
      -C "license-scan/$name" --strip-components=1
done
mkdir -p "$assets/Vidzer"
for source in native-sources/*/ license-scan/*/; do
  dest="$assets/Vidzer/$(basename "$source")"
  mkdir -p "$dest"
  find "$source" -maxdepth 1 -type f \
    \( -iname 'copying*' -o -iname 'licen[cs]e*' -o -iname 'copyright*' -o -iname 'notice*' \) \
    -exec cp -t "$dest" {} +
done
rm -rf license-scan
test -s "$input/ffmpeg_jni.o" && test -s "$input/ffmpeg-6.1.7.tar.xz"
cp -R "$input/." media3/
test -s "$extensions/REVISIONS.txt" && test -s "$extensions/media3.tar.gz"
cp -R "$extensions/." media3-extensions/
cp "$root/../LICENSE" "$root/android/ANDROID_VIDZER_PREVIEW_NOTICES.md" .
cp "$root/tool/"{build-vidzer-preview,prepare-vidzer-preview,stage-vidzer-preview-source}.sh .
cp "$root/tool/patches/"{ffmpeg-8.1-dovi-split,mpv-compatible-dolby-base,mpv-opus-ambisonics-stereo,mpv-opensles-playhead-drain}.patch .
cp "$root/android/ANDROID_VIDZER_PREVIEW_NOTICES.md" "$assets/Android-Native-Notices.md"
cp "$root/../LICENSE" "$assets/Jellyfin-Cinema-GPL-3.0.txt"
find . -type f ! -name SOURCE-SHA256SUMS.txt -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SOURCE-SHA256SUMS.txt
mkdir -p "$(dirname "$out")"
tar -czf "$out" -- .

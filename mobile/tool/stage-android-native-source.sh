#!/usr/bin/env bash
# Stage verified corresponding source and notices for the exact ARM64 build.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
media3="${1:?Media3 corresponding-source directory required}"
out="${2:?versioned source asset output required}"
out="$(realpath -m "$out")"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
[[ -s "$media3/ffmpeg_jni.o" && -s "$media3/ffmpeg-6.1.7.tar.xz" ]]
base=https://github.com/immuch360/libmpv-builds/releases/download/libmpv-android-20261112-1
cd "$work"
mkdir media-kit-libmpv media3-audio
for name in libmpv-android-20261112-1-sources.tar.xz libmpv-android-20261112-1-licenses.tar.gz; do
  curl --fail --silent --show-error --location --retry 2 --max-time 240 "$base/$name" -o "media-kit-libmpv/$name"
done
sha256sum --check <<'PINNED'
f0ffda9f38370c78e357a24ecb98364cb1ff54cc78db75fec7dc8022e7a51c2c  media-kit-libmpv/libmpv-android-20261112-1-sources.tar.xz
897d7d9dd838105038810e8a0aff69f59fb6cc9a2d639349819e445a0e00cfb9  media-kit-libmpv/libmpv-android-20261112-1-licenses.tar.gz
PINNED
cp -R "$media3/." media3-audio/
cp "$root/android/ANDROID_NATIVE_NOTICES.md" "$root/../LICENSE" .
cp "$root/tool/stage-android-native-source.sh" .
find . -type f ! -name SOURCE-SHA256SUMS.txt -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SOURCE-SHA256SUMS.txt
mkdir -p "$(dirname "$out")"
tar -czf "$out" -- .

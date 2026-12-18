#!/usr/bin/env bash
# Opt-in ARM64 preview only. Never edit the shared SDK / pub cache.
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(realpath -m "${1:?runner staging directory}")"
mkdir -p "$stage"
rebuilt="${2:-}"
if [[ -n "$rebuilt" ]]; then
  rebuilt="$(realpath "$rebuilt")"
  (cd "$(dirname "$rebuilt")" && sha256sum -c libmpv.sha256)
fi
url=https://github.com/vidzer-app/libmpv-android-video-build/releases/download/v1.1.11-vidzer.2/full-arm64-v8a.jar
curl -fsSL --retry 2 --max-time 140 "$url" -o "$stage/arm64.jar"
printf '%s  %s\n' d1d7be9ef36fdeb8fcf49b27d20567737aa135795230344d3b8230b1fb345a4b "$stage/arm64.jar" | sha256sum -c -
python3 - "$stage" "$rebuilt" <<'PY'
import hashlib, json, pathlib, shutil, sys, urllib.parse, zipfile
stage = pathlib.Path(sys.argv[1])
jar = stage / 'arm64.jar'
if sys.argv[2]:
    replacement = pathlib.Path(sys.argv[2]).read_bytes()
    assert b'Cinema P5: requesting HEVC P010 output' in replacement
    so = 'lib/arm64-v8a/libmpv.so'
    helper = 'lib/arm64-v8a/libmediakitandroidhelper.so'
    new = stage / 'p010-arm64.jar'
    with zipfile.ZipFile(jar) as source, zipfile.ZipFile(new, 'w') as out:
        assert source.namelist().count(so) == source.namelist().count(helper) == 1
        assert hashlib.sha256(source.read(helper)).hexdigest() == 'b2fc0cb6daefb8213ab0ce2c633ddffc08f85181a46d4a9329b3cb8e6c35d23f'
        for info in source.infolist():
            out.writestr(info.filename, replacement if info.filename == so else source.read(info),
                         compress_type=info.compress_type)
    jar = new
md5 = hashlib.md5(jar.read_bytes(), usedforsecurity=False).hexdigest()
cfg = pathlib.Path('.dart_tool/package_config.json').resolve()
entry = next(x for x in json.loads(cfg.read_text())['packages'] if x['name'] == 'media_kit_libs_android_video')
uri = urllib.parse.urlparse(urllib.parse.urljoin(cfg.as_uri(), entry['rootUri']))
assert uri.scheme == 'file'
source = pathlib.Path(urllib.parse.unquote(uri.path))
assert source.name == 'media_kit_libs_android_video-1.3.8'
plugin = stage / 'media_kit_libs_android_video'
shutil.copytree(source, plugin)
gradle = plugin / 'android/build.gradle'
text = gradle.read_text()
old = 'https://github.com/media-kit/libmpv-android-video-build/releases/download/v1.1.7/default-arm64-v8a.jar'
old_md5 = '83df25b61193af8fa815e373143ac9af'
assert text.count(old) == text.count(old_md5) == 1
text = '\n'.join(line for line in text.splitlines()
    if not any(f'/default-{abi}.jar"' in line for abi in ['armeabi-v7a', 'x86_64', 'x86']))
text = text.replace(old, jar.as_uri()).replace(old_md5, md5)
gradle.write_text(text + '\n')
pathlib.Path('pubspec_overrides.yaml').write_text(
    'dependency_overrides:\n  media_kit_libs_android_video:\n    path: ' + json.dumps(str(plugin)) + '\n')
PY
flutter pub get --offline

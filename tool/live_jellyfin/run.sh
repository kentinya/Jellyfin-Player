#!/usr/bin/env bash
# Run only against the temporary Jellyfin server started by this script.
set -euo pipefail
cd "$(dirname "$0")/../.."
d="$(mktemp -d)"
pid=
cleanup() {
  local status=$?
  if [[ -n "$pid" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  if [[ "$status" -ne 0 && -f "$d/server.log" ]]; then
    tail -n 40 "$d/server.log"
  fi
  rm -rf -- "$d"
  exit "$status"
}
trap cleanup EXIT
binary="${1:-}"
if [[ -z "$binary" ]]; then
  curl --fail --silent --show-error --location --retry 2 --max-time 150 \
    'https://repo.jellyfin.org/files/server/linux/stable/v12.4/amd64/jellyfin_12.4-amd64.tar.xz' \
    -o "$d/server.tar.xz"
  (cd "$d"; echo '29831bfda5699018d1d3058085c6b837fb31da34b5eab3c98259aa12da80375f  server.tar.xz' | sha256sum --check)
  tar -xJf "$d/server.tar.xz" -C "$d"
  binary="$d/jellyfin/jellyfin"
fi
mkdir -p "$d"/{config,data,cache,logs,media}
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
cat > "$d/config/network.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<NetworkConfiguration>
  <InternalHttpPort>$port</InternalHttpPort>
  <LocalNetworkAddresses><string>127.0.0.1</string></LocalNetworkAddresses>
  <EnableRemoteAccess>false</EnableRemoteAccess>
  <AutoDiscovery>false</AutoDiscovery>
  <EnableUPnP>false</EnableUPnP>
</NetworkConfiguration>
XML
ffmpeg -v error -f lavfi -i 'color=c=black:s=320x180:r=12' \
  -f lavfi -i 'anullsrc=r=48000:cl=stereo' \
  -f lavfi -i 'sine=frequency=440:sample_rate=48000' \
  -map 0:v -map 1:a -map 2:a -metadata:s:a:0 language=eng \
  -metadata:s:a:1 language=jpn -t 360 -c:v libx264 -pix_fmt yuv420p \
  -c:a aac -movflags +faststart "$d/media/Cinema CI Synthetic.mp4"
cat > "$d/media/Cinema CI Synthetic.eng.srt" <<'SRT'
1
00:00:00,000 --> 00:00:02,000
Cinema CI subtitle
SRT
cat > "$d/media/Cinema CI Synthetic.nfo" <<'NFO'
<movie><title>Cinema CI Synthetic</title><lockdata>true</lockdata></movie>
NFO
# The fixture has no external data dependencies. Fail fast if its server
# attempts to contact a metadata provider rather than scanning local bytes.
env HTTP_PROXY=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 \
  http_proxy=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1 \
  NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost \
  "$binary" --datadir "$d/data" --configdir "$d/config" --cachedir "$d/cache" \
  --logdir "$d/logs" --ffmpeg "$(command -v ffmpeg)" --nowebclient --nonetchange \
  > "$d/server.log" 2>&1 &
pid=$!
export CINEMA_TEST_URL="http://127.0.0.1:$port"
export CINEMA_TEST_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
export NO_PROXY="127.0.0.1,localhost"
export no_proxy="$NO_PROXY"
python3 tool/live_jellyfin/prepare.py --url "$CINEMA_TEST_URL" --media "$d/media"
flutter test --no-pub --reporter expanded tool/live_jellyfin/live_jellyfin_test.dart

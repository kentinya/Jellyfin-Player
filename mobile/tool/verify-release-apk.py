"""Verify a production-layout APK with the Android SDK, without accessing a key."""
import argparse
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys

APP = "app.jellyfincinema.jellyfin_cinema_mobile.stable"

def fingerprint(value):
    return re.sub(r"[:\s]", "", value).lower()

def verify(cert_output, badging, *, expected, version, code):
    # Android SDKs report signer data as numbered signers, SDK-range
    # signers, or signature-scheme lines, for example "V2 Signer:".
    line_pattern = re.compile(
        r"^\s*((?:V[1-4](?:\.[0-9]+)?\s+)?Signer"
        r"(?:\s+#[0-9]+|\s+\(minSdkVersion\s*=\s*[0-9]+"
        r"(?:\s*,\s*maxSdkVersion\s*=\s*[0-9]+)?\))?)"
        r"\s*:?\s+certificate\s+(SHA-256 digest|DN):\s*(.*?)\s*$", re.IGNORECASE)
    reported = set()
    fingerprints = set()
    numbered = set()
    for line in cert_output.splitlines():
        match = line_pattern.match(line)
        if not match:
            continue
        label, field, value = match.groups()
        if field.lower() == "dn":
            if re.search(r"\bCN\s*=\s*Android Debug\b", value, re.IGNORECASE):
                raise ValueError("APK used the Android Debug certificate")
            continue
        digest = fingerprint(value)
        if not re.fullmatch(r"[a-f0-9]{64}", digest):
            raise ValueError("apksigner returned an invalid SHA-256 certificate digest")
        reported.add(label)
        fingerprints.add(digest)
        if (number := re.search(r"#([0-9]+)$", label)) is not None:
            numbered.add(number[1])
    if not fingerprints:
        public_lines = [line.strip() for line in cert_output.splitlines()
                        if "certificate SHA-256 digest" in line][:6]
        raise ValueError(f"No supported APK signer lines; apksigner returned: {public_lines}")
    if fingerprints != {fingerprint(expected)} or len(numbered) > 1:
        raise ValueError(f"Expected only the approved signer ({fingerprint(expected)}), got {sorted(fingerprints)}")
    print(f"Checked the approved certificate across apksigner labels: {', '.join(sorted(reported))}")
    package = next((line.split(":", 1)[1] for line in badging.splitlines()
                    if line.startswith("package:")), "")
    metadata = dict(value.split("=", 1) for value in shlex.split(package) if "=" in value)
    for key, expected_value in {
        "name": APP, "versionCode": str(code), "versionName": version,
    }.items():
        if metadata.get(key) != expected_value:
            raise ValueError(f"APK {key}: expected {expected_value!r}, got {metadata.get(key)!r}")
    if any(line.lstrip().startswith("application-debuggable") for line in badging.splitlines()):
        raise ValueError("APK contains android:debuggable=true")
    print(f"Verified non-debuggable {APP}, version {version} ({code}), certificate {fingerprint(expected)}")

def tools(root):
    sdk = root / "build-tools"
    candidates = [p for p in sdk.iterdir() if p.is_dir()
                  and all(os.access(p / binary, os.X_OK) and (p / binary).is_file()
                          for binary in ("apksigner", "aapt"))]
    if not candidates:
        raise ValueError(f"No installed Android build-tools version with executable apksigner and aapt in {sdk}")
    path = max(candidates, key=lambda p: tuple(int(n) for n in re.findall(r"\d+", p.name)))
    print(f"Verifying with Android build-tools {path.name}")
    return path / "apksigner", path / "aapt"

def command(args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=90)
    if result.returncode:
        raise ValueError(f"{Path(args[0]).name} failed ({result.returncode}): {result.stderr.strip() or result.stdout.strip()}")
    return result.stdout

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sdk", required=True, type=Path)
    p.add_argument("--apk", required=True, type=Path)
    p.add_argument("--expected-sha256", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--version-code", required=True, type=int)
    args = p.parse_args()
    if not re.fullmatch(r"[0-9a-f]{64}", fingerprint(args.expected_sha256)):
        p.error("expected certificate SHA-256 must contain 64 hex digits")
    try:
        signer, aapt = tools(args.sdk)
        certs = command([signer, "verify", "--verbose", "--print-certs", args.apk])
        badging = command([aapt, "dump", "badging", args.apk])
        verify(certs, badging, expected=args.expected_sha256, version=args.version, code=args.version_code)
    except (ValueError, OSError, subprocess.TimeoutExpired) as exc:
        print(f"Android release verification failed: {exc}", file=sys.stderr)
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())

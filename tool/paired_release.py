"""Stage both platform sets on one draft; publish only after server-side hash verification."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from publish_windows_release import REPO, checked_files
from verify_windows_bundle import sha256 as stream_sha256
from windows_release_gate import verify_from_checkout

STABLE = re.compile(r"v[1-9][0-9]{0,2}\.(?:0|[1-9][0-9]{0,2})\.(?:0|[1-9][0-9]{0,2})")
SHA256 = re.compile(r"[a-f0-9]{64}")
WINDOWS_NATIVE_SOURCE = "7183615e85410957e71a7c3927356019d329591121fdf24fb90f29b8cf4f9073"


def verify_evidence(tag, signer_sha):
    if not STABLE.fullmatch(tag):
        raise ValueError("A stable vMAJOR.MINOR.PATCH tag is required")
    if not SHA256.fullmatch(signer_sha):
        raise ValueError("Expected lowercase SHA256 Android certificate fingerprint")
    for path in ["pubspec.yaml", "mobile/pubspec.yaml"]:
        version = re.findall(r"^version:\s*([^\s+]+)\+[0-9]+\s*$",
                             Path(path).read_text(encoding="utf-8"), re.MULTILINE)
        if version != [tag[1:]]:
            raise ValueError(f"{path} does not match {tag}")
    verify_from_checkout(tag)
    doc = Path("docs/android-release-evidence.md").read_text(encoding="utf-8")
    if re.findall(r"^Target release: (.+)$", doc, re.MULTILINE) != [tag]:
        raise ValueError("Android evidence is not for this exact version")
    if re.findall(r"^Signing certificate SHA-256: (.+)$", doc, re.MULTILINE) != [signer_sha]:
        raise ValueError("Android evidence must contain the approved certificate fingerprint")
    checks = re.findall(r"^\s*[-*] \[([ xX])] (.+)$", doc, re.MULTILINE)
    if len(checks) != 6 or any(mark.lower() != "x" or not line.partition(" — Evidence: ")[2].strip()
                                for mark, line in checks):
        raise ValueError("Android distribution, signing, or test evidence is incomplete")
    if not Path("LICENSE").is_file() or not Path("LICENSING.md").is_file():
        raise ValueError("Application license and notices must be present")
    notes = Path(f"docs/releases/{tag}.md")
    if not notes.is_file() or not notes.stat().st_size:
        raise ValueError("Missing versioned release notes")
    return notes


def _digest(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size == 0:
        raise ValueError(f"Missing, empty or non-regular asset: {path.name}")
    with path.open("rb") as stream:
        return stream_sha256(stream)


def _paths(directory, expected):
    paths = {path.name: path for path in directory.iterdir()}
    if paths.keys() != set(expected):
        raise ValueError(f"Unexpected assets in {directory.name}")
    return paths


def all_files(tag, root):
    if not STABLE.fullmatch(tag):
        raise ValueError("Stable version required")
    windows, digests = checked_files(tag, root / "windows")
    if any(windows[name].is_symlink() or not windows[name].stat().st_size for name in windows):
        raise ValueError("Windows packages must be regular files")
    win = f"Jellyfin-Cinema-{tag[1:]}-Windows-x64-Libmpv-Corresponding-Source.tar.xz"
    source = _paths(root / "windows-source", [win])
    if _digest(source[win]) != WINDOWS_NATIVE_SOURCE:
        raise ValueError("Unexpected Windows corresponding-source archive")
    prefix = f"Jellyfin-Cinema-{tag[1:]}-Android-ARM64"
    apk, native = f"{prefix}.apk", f"{prefix}-Native-Source.tar.gz"
    android_checksums = "SHA256SUMS-Android.txt"
    android = _paths(root / "android", [apk, native, android_checksums])
    android_digests = {name: _digest(path) for name, path in android.items()}
    lines = android[android_checksums].read_text(encoding="ascii").splitlines()
    expected = {f"{android_digests[asset]}  {asset}" for asset in (apk, native)}
    if len(lines) != 2 or set(lines) != expected:
        raise ValueError("Android checksums do not match the two staged assets")
    return windows | source | android, digests | {win: WINDOWS_NATIVE_SOURCE} | android_digests


def missing_assets(release, digests):
    seen = set()
    for asset in release.get("assets", []):
        name = asset.get("name")
        if (name not in digests or name in seen or asset.get("state") != "uploaded"
                or asset.get("digest") != "sha256:" + digests[name]):
            raise ValueError(f"Draft asset is unexpected or differs from the verified bytes: {name}")
        seen.add(name)
    return sorted(set(digests).difference(seen))


def publish(repo, tag, sha, notes, root, run=subprocess.run):
    if not REPO.fullmatch(repo) or not re.fullmatch(r"[a-f0-9]{40}", sha):
        raise ValueError("Invalid repository or checkout commit")
    paths, digests = all_files(tag, root)

    def api(endpoint, method=None, payload=None):
        args = ["gh", "api", endpoint]
        if method:
            args += ["--method", method, "--input", "-"]
        result = run(args, input=json.dumps(payload) if method else None,
                     capture_output=True, check=True, text=True, timeout=90)
        return json.loads(result.stdout)

    combined = root / "SHA256SUMS-All.txt"
    combined.write_text("".join(f"{digest}  {name}\n"
                                for name, digest in sorted(digests.items())),
                        encoding="ascii", newline="\n")
    paths[combined.name] = combined
    digests[combined.name] = _digest(combined)

    endpoint = f"repos/{repo}/releases"
    tag_endpoint = f"repos/{repo}/git/ref/tags/{tag}"

    def ensure_unbound_or_exact_tag():
        # A draft normally has no tag yet. If a tag exists, it must already
        # point to this exact commit; do not overwrite or repurpose it.
        refs = api(f"repos/{repo}/git/matching-refs/tags/{tag}")
        exact = [ref for ref in refs if ref["ref"] == f"refs/tags/{tag}"]
        if exact:
            target = exact[0]["object"]
            if len(exact) != 1 or target["type"] != "commit" or target["sha"] != sha:
                raise ValueError("Release tag already points to a different object")

    ensure_unbound_or_exact_tag()
    # List includes drafts for this repository's workflow identity. Never
    # overwrite an existing Release or reuse a draft made for a different SHA.
    result = run(["gh", "api", "--paginate", "--slurp", endpoint],
                 capture_output=True, check=True, text=True, timeout=90)
    found = [entry for page in json.loads(result.stdout) for entry in page
             if entry.get("tag_name") == tag]
    if len(found) > 1:
        raise ValueError("Conflicting Releases for this version")
    body = notes.read_text(encoding="utf-8")
    if found:
        release = found[0]
        if (release.get("draft") is not True or release.get("target_commitish") != sha
                or release.get("body") != body):
            raise ValueError("Existing Release differs; no upload or edit performed")
    else:
        release = api(endpoint, "POST", {"tag_name": tag, "target_commitish": sha,
                      "name": f"Jellyfin Cinema {tag[1:]} · Windows + Android",
                      "body": body, "draft": True, "prerelease": False})
    resource = f"{endpoint}/{int(release['id'])}"
    if release.get("draft") is not True or release.get("target_commitish") != sha:
        raise ValueError("GitHub did not return the expected draft")
    missing = missing_assets(api(resource), digests)
    if missing:
        run(["gh", "release", "upload", tag, "--repo", repo,
             *(str(paths[name]) for name in missing)], check=True, timeout=600)
    draft = api(resource)
    if draft.get("draft") is not True or missing_assets(draft, digests):
        raise ValueError("Both asset sets must be verified before publishing")
    ensure_unbound_or_exact_tag()
    final = api(resource, "PATCH", {"draft": False, "make_latest": "true"})
    ref = api(tag_endpoint)
    if (final.get("draft") is not False or missing_assets(final, digests)
            or ref["object"]["sha"] != sha or ref["object"]["type"] != "commit"):
        raise ValueError("Could not verify the public release against the candidate")
    print(final["html_url"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["verify", "publish"])
    action = parser.parse_args().action
    tag = os.environ["RELEASE_TAG"]
    notes = verify_evidence(tag, os.environ["ANDROID_SIGNER_SHA256"])
    if action == "publish":
        publish(os.environ["RELEASE_REPO"], tag, os.environ["RELEASE_SHA"],
                notes, Path("release-assets"))

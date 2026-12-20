"""Owner acceptance only. This tool cannot publish a release."""
import hashlib
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen

REPO = "kentinya/Jellyfin-Player"
API = f"https://api.github.com/repos/{REPO}"
BASE = "Jellyfin-Cinema-1.1.0"
WINDOWS = {
    f"{BASE}-Windows-x64-Setup.exe": "dist",
    f"{BASE}-Windows-x64-portable.zip": "dist",
    f"{BASE}-Windows-x64-Libmpv-Corresponding-Source.tar.xz": "dist/windows-native-source",
    "SHA256SUMS.txt": "dist",
}
ANDROID = {
    f"{BASE}-Android-ARM64.apk": "mobile/build/android-release",
    f"{BASE}-Android-ARM64-Native-Source.tar.gz": "mobile/build/android-release",
    "SHA256SUMS-Android.txt": "mobile/build/android-release",
}


def request(url, method="GET", *, payload=None, content_type="application/json"):
    parsed = urlsplit(url)
    if parsed.scheme != "https" or parsed.netloc not in {"api.github.com", "uploads.github.com"}:
        raise ValueError("Refusing to send workflow token to an unexpected host")
    headers = {"Authorization": "Bearer " + os.environ["GH_TOKEN"],
               "Accept": "application/vnd.github+json", "Content-Type": content_type,
               "User-Agent": "Jellyfin-Cinema-acceptance"}
    with urlopen(Request(url, headers=headers, data=payload, method=method), timeout=240) as response:
        return json.load(response)


def checked_draft(release_id, tag, sha):
    info = request(f"{API}/releases/{release_id}")
    if (info.get("draft") is not True or info.get("prerelease") is not True
            or info.get("tag_name") != tag or info.get("target_commitish") != sha):
        raise ValueError("Not the matching unpublished acceptance draft")
    return info


def main(command):
    if (os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("GITHUB_REPOSITORY") != REPO
            or os.environ.get("GITHUB_REF") != "refs/heads/verify/paired-acceptance"):
        raise ValueError("Expected the restricted acceptance workflow")
    run_id = str(int(os.environ["GITHUB_RUN_ID"]))
    attempt = str(int(os.environ["GITHUB_RUN_ATTEMPT"]))
    tag = f"v1.1.0-qa.{run_id}.{attempt}"
    sha = os.environ["GITHUB_SHA"]
    if command == "create":
        info = request(f"{API}/releases", "POST", payload=json.dumps({
            "tag_name": tag,
            "target_commitish": sha,
            "name": "Jellyfin Cinema 1.1.0 双平台验收包（勿公开）",
            "draft": True,
            "prerelease": True,
            "body": "仅供仓库维护者验收，不是公开版本。请勿点击 Publish。\n\n"
                    "Windows：运行 Setup.exe；可用 portable.zip 先试播。"
                    "如从 v1.0.2 覆盖安装，先关闭旧版。\n\n"
                    "Android：安装 ARM64 APK，使用正式签名及稳定包名，和旧调试预览可并存。"
                    "首次使用需连接 Jellyfin。\n\n"
                    "请记录系统版本、续播、音轨/字幕与实际 HDR 输出。此草稿不构成稳定版验收。"
        }).encode("utf-8"))
        release_id = int(info["id"])
        checked_draft(release_id, tag, sha)
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
            print(f"draft={release_id}", file=out)
        return

    release_id = int(os.environ["QA_DRAFT"])
    info = checked_draft(release_id, tag, sha)
    if command == "verify":
        assets = {entry["name"]: entry for entry in info["assets"]}
        if len(info["assets"]) != len(assets) or assets.keys() != (WINDOWS | ANDROID).keys():
            raise ValueError("The acceptance draft does not contain both exact platform sets")
        for data in assets.values():
            if (data.get("state") != "uploaded" or not data.get("size", 0)
                    or not re.fullmatch("sha256:[a-f0-9]{64}", data.get("digest", ""))):
                raise ValueError(f"Asset incomplete: {data['name']}")
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
            print(f"Owner-only draft: {info['html_url']}", file=out)
        print(f"Owner-only draft: {info['html_url']}")
        return

    files = {"upload-windows": WINDOWS, "upload-android": ANDROID}[command]
    upload = info["upload_url"].split("{", 1)[0]
    if upload != f"https://uploads.github.com/repos/{REPO}/releases/{release_id}/assets":
        raise ValueError("Unexpected GitHub upload URL")
    for name, folder in files.items():
        content = (Path(folder) / name).read_bytes()
        if not content:
            raise ValueError(f"Empty asset: {name}")
        checked_draft(release_id, tag, sha)
        uploaded = request(upload + "?" + urlencode({"name": name}), "POST", payload=content,
                           content_type="application/octet-stream")
        if (uploaded.get("name") != name or uploaded.get("state") != "uploaded"
                or uploaded.get("digest") != "sha256:" + hashlib.sha256(content).hexdigest()):
            raise ValueError(f"GitHub asset hash mismatch: {name}")
        print(f"Verified draft asset: {name}", flush=True)


if __name__ == "__main__":
    main(sys.argv[1])

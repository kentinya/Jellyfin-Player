"""Upgrade an archived build 98 installation on a disposable Windows runner."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from smoke_windows_installer import (
    remove_temp_tree, run, verify_install, verify_uninstalled,
)
from verify_windows_bundle import sha256


EXE = "jellyfin_universal_player.exe"
AOT = "data/app.so"
BASELINE = "Jellyfin-Cinema-1.0.0-rc.9-Windows-x64-Setup.exe"


def checked_baseline(directory, name=BASELINE):
    setup = directory / name
    entries = (directory / "SHA256SUMS.txt").read_text(encoding="utf-8-sig").splitlines()
    pattern = r"([a-fA-F0-9]{64})[ \t]+" + re.escape(name)
    hashes = [match[1].lower() for line in entries if (match := re.fullmatch(pattern, line))]
    with setup.open("rb") as stream:
        if hashes != [sha256(stream)]:
            raise ValueError("Baseline setup checksum is missing, duplicated or wrong")
    return setup.resolve()


def digest(path):
    with path.open("rb") as stream:
        return sha256(stream)


def profile_path(root, identity):
    # The Windows secure storage plugin derives its profile directory from these PE fields.
    names = [identity.get(key) for key in ("CompanyName", "ProductName")]
    if any(not isinstance(n, str) or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_. -]*", n)
           or n.endswith((".", " ")) for n in names):
        raise ValueError(f"Unexpected Windows app identity: {identity}")
    return root.joinpath(*names)


def player_probe(exe, identity_only=False):
    script = Path(__file__).with_name("check_installed_window.ps1").resolve()
    command = ["pwsh", "-NoProfile", "-NonInteractive", "-File", str(script),
               "-Executable", str(exe)]
    if identity_only:
        result = subprocess.run([*command, "-IdentityOnly"], check=True, timeout=10,
                                capture_output=True, encoding="utf-8")
        return json.loads(result.stdout)
    subprocess.run(command, check=True, timeout=35)
    return None


def smoke(baseline, dist, release, runner_temp, appdata, baseline_name=BASELINE):
    old_setup = checked_baseline(baseline, baseline_name)
    candidates = sorted(dist.glob("*-Setup.exe"))
    if len(candidates) != 1:
        raise ValueError(f"Expected one candidate setup EXE, found: {candidates}")
    setup_flags = ("/SP-", "/NOICONS", "/MERGETASKS=!desktopicon", "/RESTARTEXITCODE=10")
    with tempfile.TemporaryDirectory(prefix="Jellyfin upgrade ", dir=runner_temp,
                                     ignore_cleanup_errors=True) as temp:
        root = Path(temp)
        installed = root / "player"
        old_log, new_log, uninstall_log = (root / f"{name}.log" for name in
                                           ("baseline", "upgrade", "uninstall"))
        try:
            run(old_setup, old_log, f"/DIR={installed}", *setup_flags)
            exe = installed / EXE
            old_aot = digest(installed / AOT)
            old_identity = player_probe(exe, identity_only=True)
            profile = profile_path(appdata, old_identity)
            profile.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(prefix="Jellyfin CI ", dir=profile) as fixture:
                marker = Path(fixture) / "upgrade-profile-fixture.txt"
                contents = b"Synthetic fixture, not a Jellyfin session or token.\n"
                marker.write_bytes(contents)
                # Omit /DIR deliberately: Setup must reuse the registered old install path.
                run(candidates[0].resolve(), new_log, *setup_flags)
                count, uninstaller = verify_install(release, installed)
                if old_aot == digest(installed / AOT):
                    raise ValueError("Candidate did not replace the baseline Dart program")
                if old_identity != player_probe(exe, identity_only=True):
                    raise ValueError("Windows app identity changed across the upgrade")
                if marker.read_bytes() != contents:
                    raise ValueError("Synthetic Windows profile fixture changed during upgrade")
                player_probe(exe)
                run(uninstaller, uninstall_log)
                verify_uninstalled(installed)
                if marker.read_bytes() != contents:
                    raise ValueError("Synthetic Windows profile fixture changed during uninstall")
        except Exception:
            for log in (old_log, new_log, uninstall_log):
                if not log.is_file():
                    continue
                try:
                    print(f"{log.name}:\n" + "\n".join(
                        log.read_text(encoding="utf-8-sig", errors="replace").splitlines()[-25:]),
                        flush=True)
                except OSError:
                    pass
            raise
        remove_temp_tree(root)
    print(f"Overwrote {baseline_name} in its registered directory; {count} installed files match, "
          "the candidate opened its window, and the synthetic profile fixture stayed intact.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--baseline-name", choices=[BASELINE, "Jellyfin-Cinema-1.0.2-Windows-x64-Setup.exe"], default=BASELINE)
    parser.add_argument("--dist", type=Path, default=Path("dist"))
    parser.add_argument("--release", type=Path,
                        default=Path("build/windows/x64/runner/Release"))
    options = parser.parse_args()
    runner_temp, appdata = os.environ.get("RUNNER_TEMP"), os.environ.get("APPDATA")
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true" or not runner_temp or not appdata:
        parser.error("Use a disposable Windows GitHub Actions runner")
    smoke(options.baseline, options.dist, options.release, runner_temp, Path(appdata), options.baseline_name)

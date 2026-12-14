"""Install and uninstall the current setup on a disposable Windows CI runner."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

from verify_windows_bundle import REQUIRED, sha256


def file_map(root):
    return {path.relative_to(root).as_posix(): path
            for path in root.rglob("*") if path.is_file()}


def verify_install(release, installed):
    expected = file_map(release)
    actual = file_map(installed)
    if not REQUIRED <= expected.keys():
        raise ValueError(f"Missing compiled files: {sorted(REQUIRED - expected.keys())}")
    extras = actual.keys() - expected.keys()
    uninstallers = sorted(name for name in extras if re.fullmatch(r"unins[0-9]{3}\.exe", name))
    if len(uninstallers) != 1:
        raise ValueError(f"Expected one Inno uninstaller, found: {uninstallers}")
    uninstaller = uninstallers[0]
    # Inno stores its uninstall log beside the executable and may localize its messages.
    stem = uninstaller.removesuffix(".exe")
    if stem + ".dat" not in extras:
        raise ValueError("Inno uninstall data is missing")
    unexpected = extras - {uninstaller, stem + ".dat", stem + ".msg"}
    missing = expected.keys() - actual.keys()
    if unexpected or missing:
        raise ValueError(f"Installed file list differs: missing={sorted(missing)}, "
                         f"extra={sorted(unexpected)}")
    for name in sorted(expected):
        with actual[name].open("rb") as installed_file, expected[name].open("rb") as compiled_file:
            if sha256(installed_file) != sha256(compiled_file):
                raise ValueError(f"Installed file differs: {name}")
    return len(expected), actual[uninstaller]


def run(executable, log, *args):
    subprocess.run([str(executable), "/VERYSILENT", "/SUPPRESSMSGBOXES",
                    "/NORESTART", f"/LOG={log}", *args], check=True, timeout=120)


def verify_uninstalled(installed, seconds=15):
    # The uninstaller can finish removing its own file after its process exits.
    deadline = time.monotonic() + seconds
    while remaining := file_map(installed):
        if time.monotonic() >= deadline:
            raise ValueError(f"Files left after uninstall: {sorted(remaining)}")
        time.sleep(0.25)


def remove_temp_tree(root, seconds=15):
    # Inno's detached cleanup process can still hold the uninstall log open
    # after the application files disappear. Retry only Windows sharing locks.
    deadline = time.monotonic() + seconds
    while True:
        try:
            shutil.rmtree(root)
            return
        except PermissionError as error:
            if (getattr(error, "winerror", None) not in {32, 33}
                    or time.monotonic() >= deadline):
                raise
            time.sleep(0.25)


def smoke(dist, release, runner_temp):
    installers = sorted(dist.glob("*-Setup.exe"))
    if len(installers) != 1:
        raise ValueError(f"Expected one setup EXE, found: {installers}")
    # Deliberately include a space to exercise command line quoting.
    with tempfile.TemporaryDirectory(prefix="Jellyfin installer ", dir=runner_temp,
                                     ignore_cleanup_errors=True) as temp:
        root = Path(temp)
        installed = root / "player"
        logs = [root / "setup.log", root / "uninstall.log"]
        try:
            run(installers[0].resolve(), logs[0], "/SP-", f"/DIR={installed}",
                "/NOICONS", "/MERGETASKS=!desktopicon", "/RESTARTEXITCODE=10")
            count, uninstaller = verify_install(release, installed)
            run(uninstaller, logs[1])
            verify_uninstalled(installed)
        except Exception:
            for log in logs:
                if log.is_file():
                    try:
                        tail = log.read_text(encoding="utf-8-sig", errors="replace").splitlines()[-25:]
                    except OSError as error:
                        print(f"{log.name} unavailable: {error}", flush=True)
                    else:
                        print(f"{log.name}:\n" + "\n".join(tail), flush=True)
            raise
        remove_temp_tree(root)
    print(f"Installed {count} files matching the compiled bundle; uninstall removed them all.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dist", type=Path, default=Path("dist"))
    parser.add_argument("--release", type=Path,
                        default=Path("build/windows/x64/runner/Release"))
    options = parser.parse_args()
    runner_temp = os.environ.get("RUNNER_TEMP")
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true" or not runner_temp:
        parser.error("Use a disposable Windows GitHub Actions runner")
    smoke(options.dist, options.release, runner_temp)

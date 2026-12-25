import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from paired_release import all_files, missing_assets, verify_config


class PairedRelease(unittest.TestCase):
    def stage(self, root):
        for name in ("windows", "windows-source", "android"):
            (root / name).mkdir()
        for directory, names, sums in [
            ("windows", ["Jellyfin-Cinema-1.0.3-Windows-x64-Setup.exe",
                         "Jellyfin-Cinema-1.0.3-Windows-x64-portable.zip"], "SHA256SUMS.txt"),
            ("android", ["Jellyfin-Cinema-1.0.3-Android-ARM64.apk",
                         "Jellyfin-Cinema-1.0.3-Android-ARM64-Native-Source.tar.gz"],
                         "SHA256SUMS-Android.txt"),
        ]:
            for name in names:
                (root / directory / name).write_bytes(name.encode())
            (root / directory / sums).write_text(
                "".join(f"{hashlib.sha256(n.encode()).hexdigest()}  {n}\n" for n in names)
            )
        w = root / "windows-source" / "Jellyfin-Cinema-1.0.3-Windows-x64-Libmpv-Corresponding-Source.tar.xz"
        w.write_bytes(b"fixture")
        return hashlib.sha256(w.read_bytes()).hexdigest()

    def test_requires_windows_android_and_matching_native_source(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            pin = self.stage(root)
            with self.assertRaisesRegex(ValueError, "corresponding-source"):
                all_files("v1.0.3", root)
            with patch("paired_release.WINDOWS_NATIVE_SOURCE", pin):
                assets, digests = all_files("v1.0.3", root)
                self.assertEqual(len(assets), 7)
                self.assertEqual(len(digests), 7)
                (root / "android" / "Jellyfin-Cinema-1.0.3-Android-ARM64.apk").write_bytes(b"unexpected")
                with self.assertRaisesRegex(ValueError, "Android checksums"):
                    all_files("v1.0.3", root)

    def test_server_must_have_exact_uploaded_digests(self):
        wanted = {"a": "abcd", "b": "efgh"}
        partial = {"assets": [{"name": "a", "digest": "sha256:abcd", "state": "uploaded"}]}
        self.assertEqual(missing_assets(partial, wanted), ["b"])
        with self.assertRaises(ValueError):
            missing_assets({"assets": [{"name": "b", "digest": "sha256:wrong", "state": "uploaded"}]}, wanted)

    def test_release_configuration(self):
        before = Path.cwd()
        with tempfile.TemporaryDirectory() as d:
            try:
                os.chdir(d)
                Path("mobile").mkdir()
                Path("docs/releases").mkdir(parents=True)
                Path("pubspec.yaml").write_text("version: 1.0.3+10\n")
                mobile = Path("mobile/pubspec.yaml")
                mobile.write_text("version: 1.0.3+20\n")
                Path("LICENSE").touch()
                Path("LICENSING.md").touch()
                notes = Path("docs/releases/v1.0.3.md")
                notes.write_text("Release notes\n")

                self.assertEqual(verify_config("v1.0.3", "1" * 64), notes)
                with self.assertRaisesRegex(ValueError, "fingerprint"):
                    verify_config("v1.0.3", "debug")
                mobile.write_text("version: 1.0.4+21\n")
                with self.assertRaisesRegex(ValueError, "mobile/pubspec.yaml does not match"):
                    verify_config("v1.0.3", "1" * 64)
            finally:
                os.chdir(before)

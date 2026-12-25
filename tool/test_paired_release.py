import hashlib
import os
from pathlib import Path
import tempfile
import unittest

from paired_release import all_files, missing_assets, verify_config


class PairedRelease(unittest.TestCase):
    def stage(self, root):
        for name in ("windows", "android"):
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

    def test_requires_both_platforms_and_checks_asset_hashes(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            self.stage(root)
            assets, digests = all_files("v1.0.3", root)
            self.assertEqual(len(assets), 6)
            self.assertEqual(digests.keys(), assets.keys())
            native = root / "android" / "Jellyfin-Cinema-1.0.3-Android-ARM64-Native-Source.tar.gz"
            native.unlink()
            with self.assertRaisesRegex(ValueError, "Unexpected assets in android"):
                all_files("v1.0.3", root)
            native.write_bytes(b"unexpected")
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

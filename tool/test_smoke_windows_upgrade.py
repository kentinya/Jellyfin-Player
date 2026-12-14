import hashlib
from pathlib import Path
import tempfile
import unittest

from smoke_windows_upgrade import BASELINE, checked_baseline, profile_path


class UpgradeSmokeTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.setup = self.root / BASELINE
        payload = b"archived setup fixture"
        self.setup.write_bytes(payload)
        self.entry = f"{hashlib.sha256(payload).hexdigest()}  {BASELINE}\n"
        self.manifest = self.root / "SHA256SUMS.txt"

    def test_requires_exact_archived_setup_checksum(self):
        self.manifest.write_text(self.entry, encoding="utf-8-sig")
        self.assertEqual(checked_baseline(self.root), self.setup.resolve())
        self.setup.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum"):
            checked_baseline(self.root)

    def test_rejects_duplicate_checksum(self):
        self.manifest.write_text(self.entry * 2, encoding="ascii")
        with self.assertRaisesRegex(ValueError, "duplicated"):
            checked_baseline(self.root)

    def test_windows_profile_identity_stays_under_appdata(self):
        identity = {"CompanyName": "com.example", "ProductName": "jellyfin_universal_player"}
        self.assertEqual(profile_path(self.root, identity),
                         self.root / identity["CompanyName"] / identity["ProductName"])
        for invalid in ("..", "../outside", "C:\\outside", "some_name. ", "name.", "", None):
            with self.subTest(invalid=invalid), self.assertRaisesRegex(ValueError, "identity"):
                profile_path(self.root, {**identity, "ProductName": invalid})

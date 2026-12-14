import hashlib
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from verify_windows_bundle import REQUIRED, verify


class BundleTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dist = Path(tmp.name) / "dist"
        self.release = Path(tmp.name) / "release"
        self.dist.mkdir()
        self.portable = self.dist / "Cinema-portable.zip"
        self.installer = self.dist / "Cinema-Setup.exe"
        self.installer.write_bytes(b"synthetic installer")
        for name in REQUIRED:
            path = self.release / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())
        self.archive()
        self.checksums()

    def archive(self, omit=None, extra=None, corrupt=None):
        with ZipFile(self.portable, "w") as archive:
            for name in sorted(REQUIRED):
                if name != omit:
                    data = (self.release / name).read_bytes()
                    archive.writestr(name, data[::-1] if name == corrupt else data)
            if extra:
                archive.writestr(extra, b"extra")

    def checksums(self, include_installer=True):
        paths = [self.portable, self.installer] if include_installer else [self.portable]
        (self.dist / "SHA256SUMS.txt").write_text("\n".join(
            f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}" for p in paths),
            encoding="ascii")

    def test_complete(self):
        self.assertEqual(len(REQUIRED), verify(self.dist, self.release))

    def test_zip_hash_alone_does_not_hide_missing_file(self):
        self.archive(omit="flutter_windows.dll")
        self.checksums()
        with self.assertRaisesRegex(ValueError, "Portable file list differs"):
            verify(self.dist, self.release)

    def test_rejects_changed_archive_contents_with_fresh_checksum(self):
        self.archive(corrupt="data/icudtl.dat")
        self.checksums()
        with self.assertRaisesRegex(ValueError, "Portable file differs"):
            verify(self.dist, self.release)

    def test_rejects_missing_runtime_license_from_both_bundle_and_zip(self):
        name = "third_party/windows/GPL-3.0.txt"
        (self.release / name).unlink()
        self.archive(omit=name)
        self.checksums()
        with self.assertRaisesRegex(ValueError, r"missing required files: .*GPL-3[.]0"):
            verify(self.dist, self.release)

    def test_rejects_replaced_notice_with_fresh_archive_checksum(self):
        self.archive(corrupt="third_party/windows/runtime-sha256.txt")
        self.checksums()
        with self.assertRaisesRegex(ValueError, r"Portable file differs: .*runtime-sha256"):
            verify(self.dist, self.release)

    def test_rejects_missing_installer_entry(self):
        self.checksums(include_installer=False)
        with self.assertRaisesRegex(ValueError, "exactly one"):
            verify(self.dist, self.release)

    def test_rejects_stale_extra_package(self):
        (self.dist / "old.exe").write_bytes(b"old")
        with self.assertRaisesRegex(ValueError, "exactly one"):
            verify(self.dist, self.release)

    def test_rejects_archive_traversal(self):
        self.archive(extra="../bad.dll")
        self.checksums()
        with self.assertRaisesRegex(ValueError, "Unsafe"):
            verify(self.dist, self.release)

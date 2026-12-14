import shutil
import tempfile
import unittest
from pathlib import Path

from smoke_windows_installer import verify_install, verify_uninstalled
from verify_windows_bundle import REQUIRED


class InstallerSmokeTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.release = Path(temp.name) / "Release"
        self.installed = Path(temp.name) / "installed"
        for name in REQUIRED:
            path = self.release / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())
        shutil.copytree(self.release, self.installed)
        for name in ("unins000.exe", "unins000.dat"):
            (self.installed / name).touch()

    def test_exact_payload_and_uninstaller(self):
        count, uninstaller = verify_install(self.release, self.installed)
        self.assertEqual(count, len(REQUIRED))
        self.assertEqual(uninstaller, self.installed / "unins000.exe")

    def test_missing_and_unexpected_files(self):
        (self.installed / "flutter_windows.dll").unlink()
        (self.installed / "older.dll").touch()
        with self.assertRaisesRegex(ValueError, "missing=.*flutter_windows.dll.*extra=.*older.dll"):
            verify_install(self.release, self.installed)

    def test_same_size_corruption(self):
        path = self.installed / "flutter_windows.dll"
        path.write_bytes(b"X" * path.stat().st_size)
        with self.assertRaisesRegex(ValueError, "Installed file differs: flutter_windows.dll"):
            verify_install(self.release, self.installed)

    def test_missing_uninstall_log(self):
        (self.installed / "unins000.dat").unlink()
        with self.assertRaisesRegex(ValueError, "uninstall data is missing"):
            verify_install(self.release, self.installed)

    def test_detects_leftover_files(self):
        with self.assertRaisesRegex(ValueError, "Files left after uninstall"):
            verify_uninstalled(self.installed, seconds=0)
        shutil.rmtree(self.installed)
        verify_uninstalled(self.installed, seconds=0)

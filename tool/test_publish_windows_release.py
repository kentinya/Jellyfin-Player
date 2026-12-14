import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from publish_windows_release import checked_files, missing_assets, publish


class ReleaseAssetsTest(unittest.TestCase):
    tag = "v1.0.0"
    repo = "kentinya/Jellyfin-Player"
    names = ["Jellyfin-Cinema-1.0.0-Windows-x64-Setup.exe",
             "Jellyfin-Cinema-1.0.0-Windows-x64-portable.zip", "SHA256SUMS.txt"]

    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        lines = []
        for name in self.names[:2]:
            data = name.encode()
            (self.root / name).write_bytes(data)
            lines.append(f"{hashlib.sha256(data).hexdigest()}  {name}")
        (self.root / self.names[-1]).write_text("\n".join(lines), encoding="ascii")

    def release(self, names=(), draft=False):
        return {"tag_name": self.tag, "draft": draft, "assets": [
            {"name": n, "state": "uploaded",
             "digest": "sha256:" + hashlib.sha256((self.root / n).read_bytes()).hexdigest()}
            for n in names]}

    def test_uploads_only_missing_and_verifies_result(self):
        before = self.release(self.names[:1])
        after = self.release(self.names)
        calls = []

        def run(command, **_):
            calls.append(command)
            if command[1] == "api":
                return subprocess.CompletedProcess(command, 0, json.dumps(
                    before if len(calls) == 1 else after))
            return subprocess.CompletedProcess(command, 0)

        publish(self.repo, self.tag, self.root, run=run)
        self.assertEqual(len(calls), 3)
        self.assertEqual(calls[1], ["gh", "release", "upload", self.tag, "--repo", self.repo,
                                   *(str(self.root / n) for n in self.names[1:])])

    def test_no_duplicate_upload_if_already_complete(self):
        def run(command, **_):
            self.assertEqual(command[1], "api")
            return subprocess.CompletedProcess(command, 0, json.dumps(self.release(self.names)))

        publish(self.repo, self.tag, self.root, run=run)

    def test_never_replaces_different_asset(self):
        _, digests = checked_files(self.tag, self.root)
        data = self.release(self.names)
        data["assets"][0]["digest"] = "sha256:" + "0" * 64
        with self.assertRaisesRegex(ValueError, "leaving it unchanged"):
            missing_assets(data, self.tag, digests)

    def test_refuses_draft(self):
        _, digests = checked_files(self.tag, self.root)
        with self.assertRaisesRegex(ValueError, "No published Release"):
            missing_assets(self.release(draft=True), self.tag, digests)

    def test_refuses_mismatched_tag_or_checksum(self):
        with self.assertRaisesRegex(ValueError, "tag-matched"):
            checked_files("v2.0.0", self.root)
        (self.root / self.names[0]).write_bytes(b"wrong content")
        with self.assertRaisesRegex(ValueError, "checksum"):
            checked_files(self.tag, self.root)


if __name__ == "__main__":
    unittest.main()

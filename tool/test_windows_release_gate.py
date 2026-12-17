from pathlib import Path
import re
import unittest

from windows_release_gate import SECTIONS, verify


def checklist(tag, *, stable=True, binary=True, evidence=True):
    text = [f"Target release: {tag}"]
    for (name, count), status in zip(SECTIONS.items(), (stable, binary)):
        text.append("## " + name)
        for i in range(count):
            stamp = " — Evidence: evidence record" if evidence else ""
            text.append(f"- [{'x' if status else ' '}] Check {i}{stamp}")
    return "\n".join(text)


class ReleaseGateTest(unittest.TestCase):
    def test_exact_stable_candidate_all_checks_pass(self):
        verify("v1.2.3", checklist("v1.2.3"))

    def test_unchecked_stable_blocks_stable_but_not_rc_or_preview(self):
        with self.assertRaisesRegex(ValueError, "Stable qualification: Check"):
            verify("v1.2.3", checklist("v1.2.3", stable=False))
        verify("v1.2.3-rc.1", checklist("v1.2.3-rc.1", stable=False))
        verify("v1.2.3", checklist("v1.2.3", stable=False), preview=True)

    def test_distribution_rules_apply_to_rc_and_preview(self):
        for tag, preview in (("v1.2.3-rc.1", False), ("v1.2.3", True)):
            with self.assertRaisesRegex(ValueError, "Binary distribution: Check"):
                verify(tag, checklist(tag, binary=False), preview=preview)

    def test_previous_version_evidence_does_not_pass(self):
        with self.assertRaisesRegex(ValueError, "lacks sign-off for v1.2.4"):
            verify("v1.2.4", checklist("v1.2.3"))

    def test_missing_entries_or_evidence_fail_closed(self):
        with self.assertRaisesRegex(ValueError, "Required gate entries missing"):
            verify("v1.2.3", checklist("v1.2.3").rsplit("\n", 1)[0])
        with self.assertRaisesRegex(ValueError, "incomplete gates"):
            verify("v1.2.3", checklist("v1.2.3", evidence=False))

    def test_real_checklist_shape_matches_minimum_and_still_blocks_upload(self):
        pending = Path("RELEASE_CHECKLIST.md").read_text(encoding="utf-8")
        pending = re.sub(r"^Target release: .+$", "Target release: v1.2.3", pending, flags=re.MULTILINE)
        pending = re.sub(r"^(- \[)[ xX](\])", r"\1 \2", pending, flags=re.MULTILINE)
        with self.assertRaisesRegex(ValueError, "incomplete gates"):
            verify("v1.2.3", pending)


if __name__ == "__main__":
    unittest.main()

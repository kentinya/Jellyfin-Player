"""Refuse public Windows binaries unless this exact candidate passed its gates."""
import argparse
from pathlib import Path
import re


TAG = re.compile(r"v[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?")
TASK = re.compile(r"\s*[-*] \[([ xX])] (.+)")
SECTIONS = {"Stable qualification": 35, "Binary distribution": 4}


def verify(tag, checklist, *, preview=False):
    if not TAG.fullmatch(tag):
        raise ValueError(f"Invalid candidate tag: {tag}")
    targets = re.findall(r"^Target release: (.+)$", checklist, re.MULTILINE)
    if targets != [tag]:
        raise ValueError(f"RELEASE_CHECKLIST.md lacks sign-off for {tag} "
                         f"(current target: {', '.join(targets) or 'missing'})")

    sections = {}
    current = None
    for line in checklist.splitlines():
        if line.startswith("## "):
            name = line[3:].strip()
            current = None
            if name in SECTIONS:
                if name in sections:
                    raise ValueError(f"Duplicate gate section: {name}")
                current = sections[name] = []
        elif current is not None:
            match = TASK.fullmatch(line)
            if match:
                current.append(match.groups())

    for name, minimum in SECTIONS.items():
        if len(sections.get(name, [])) < minimum:
            raise ValueError(f"Required gate entries missing from {name}")
    required = ["Binary distribution"]
    if not preview and "-" not in tag:
        required.append("Stable qualification")
    blockers = [f"{name}: {detail}" for name in required
                for state, detail in sections[name]
                if state.lower() != "x" or not detail.partition(" — Evidence: ")[2].strip()]
    if blockers:
        raise ValueError("Windows publication blocked by incomplete gates:\n- " + "\n- ".join(blockers))


def verify_from_checkout(tag=None, *, preview=False):
    if preview:
        version = Path("pubspec.yaml").read_text(encoding="utf-8")
        match = re.search(r"^version:\s*([^+\s]+)\+[0-9]+\s*$", version, re.MULTILINE)
        if not match:
            raise ValueError("Missing or invalid candidate version in pubspec.yaml")
        tag = "v" + match[1]
    verify(tag, Path("RELEASE_CHECKLIST.md").read_text(encoding="utf-8"), preview=preview)
    return tag


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--tag")
    mode.add_argument("--artifact-preview", action="store_true")
    args = parser.parse_args()
    try:
        version = verify_from_checkout(args.tag, preview=args.artifact_preview)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Checked Windows publication evidence for {version}.")

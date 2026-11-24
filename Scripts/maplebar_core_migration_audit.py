#!/usr/bin/env python3
"""Read-only inventory of contracts affected by a CodexBarCore -> MapleBarCore rename.

Run from any directory. Only tracked, regular text files are examined; this tool
never rewrites the repository and never runs a build or uses network access.
"""

import argparse
from collections import defaultdict
from pathlib import Path
import re
import subprocess


IMPORT = re.compile(r"(?m)^\s*(?:@testable\s+|@_exported\s+|@_implementationOnly\s+)?import\s+CodexBarCore\b")
CONDITIONAL = re.compile(r"\bcanImport\s*\(\s*CodexBarCore\s*\)")
RESOURCE = re.compile(r"\bCodexBar_CodexBarCore\.(?:bundle|resources)\b")


def inventory(root: Path) -> dict[str, list[str]]:
    if not (root / "Package.swift").is_file():
        raise ValueError(f"Not a SwiftPM repository: {root}")
    paths = subprocess.check_output(["git", "-C", str(root), "ls-files", "-z"])
    results: dict[str, list[str]] = defaultdict(list)
    for raw in paths.split(b"\0"):
        if not raw:
            continue
        relative = raw.decode("utf-8", "surrogateescape")
        file = root / relative
        if file.is_symlink() or not file.is_file():
            continue
        try:
            content = file.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if "CodexBarCore" not in content:
            continue
        kinds = []
        remaining = content
        for regex, category in [
            (IMPORT, "swift imports"),
            (CONDITIONAL, "conditional Swift imports"),
            (RESOURCE, "resource bundle names"),
        ]:
            if regex.search(remaining):
                kinds.append(category)
                remaining = regex.sub("", remaining)
        if relative == "Package.swift":
            kinds.append("SwiftPM manifest")
            remaining = remaining.replace("CodexBarCore", "")
        if re.search(r"\bCodexBarCoreResources\b", remaining):
            kinds.append("public symbols")
            remaining = remaining.replace("CodexBarCoreResources", "")
        if "CodexBarCore" in remaining:
            kinds.append("other references (manual review)")
        for kind in kinds:
            results[kind].append(relative)
    return {kind: sorted(set(paths)) for kind, paths in sorted(results.items())}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--show", type=int, default=5, help="Example paths per group; 0 to hide")
    args = parser.parse_args()
    if args.show < 0:
        parser.error("--show cannot be negative")
    try:
        groups = inventory(args.root.resolve())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
    print("CodexBarCore → MapleBarCore: read-only migration inventory")
    for category, files in groups.items():
        print(f"{category}: {len(files)} files")
        for name in files[: args.show]:
            print(f"  {name}")
    all_files = {path for files in groups.values() for path in files}
    print(f"TOTAL: {len(all_files)} unique tracked files; no changes made")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

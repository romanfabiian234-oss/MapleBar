#!/usr/bin/env python3
"""Plan a controlled CodexBarCore -> MapleBarCore SwiftPM rename.

Default mode only prints proposed changes. --apply requires a clean, explicitly
named PR branch. Never changes stored app data, Git history, or installed apps.
"""

import argparse
import difflib
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
EXPECTED_BRANCH = "feature/maplebar-identity-1.3.1"
RESOURCE_OLD = "CodexBar_CodexBarCore"
RESOURCE_NEW = "CodexBar_MapleBarCore"
MODULE_OLD = "CodexBarCore"
MODULE_NEW = "MapleBarCore"

# These are the producers and consumers of the SwiftPM resource archive.
# The backwards-compatible resolver and its two-name test must stay untouched.
RESOURCE_CONSUMERS = {
    "Scripts/package_app.sh",
    "Scripts/verify_packaged_app_launch.sh",
    "Scripts/test_packaged_app_launch.py",
    "Tests/CodexBarTests/ExecutableSearchSecurityTests.swift",
}
SPECIAL_MANIFESTS = {
    ".github/workflows/release-cli.yml",
    "Scripts/regenerate-provider-manifests.sh",
    "Package.swift",
    "Scripts/StoreStress/Package.swift",
    "WidgetExtension/project.yml",
    "WidgetExtension/MapleBarWidgetExtension.xcodeproj/project.pbxproj",
}
IMPORT = re.compile(
    r"(?m)^([ \t]*(?:(?:@[A-Za-z_]+(?:\([^)]*\))?)[ \t]+)*import[ \t]+"
    r"(?:(?:struct|enum|protocol|class|func|var|let)[ \t]+)?)CodexBarCore\b"
)
CONDITIONAL = re.compile(
    r"(?m)^([ \t]*#(?:if|elseif)[ \t]+[^\n]*?\bcanImport[ \t]*\([ \t]*)"
    r"CodexBarCore(?=[ \t]*\))"
)
QUALIFIED = re.compile(r"\bCodexBarCore(?=\.)")


def git(root: Path, *args: str) -> str:
    return subprocess.check_output(
        ["git", "-C", str(root), *args], text=True
    )


def rewrite(path: str, original: str) -> str:
    result = original
    if path == "Package.swift":
        # Preserve directory names and the upstream package identity during this stage.
        preserved = 'path: "Sources/CodexBarCore"'
        if original.count(preserved) != 1:
            raise ValueError("Expected a single explicit CodexBarCore source path")
        placeholder = "@@PRESERVE_CORE_SOURCE_DIR@@"
        if placeholder in original:
            raise ValueError("Placeholder collision")
        result = result.replace(preserved, placeholder)
        result = re.sub(r"\bCodexBarCore\b", MODULE_NEW, result)
        result = result.replace(placeholder, preserved)
    elif path == "Scripts/StoreStress/Package.swift":
        result = result.replace('name: "CodexBarCore"', 'name: "MapleBarCore"')
    elif path in {
        "WidgetExtension/project.yml",
        "WidgetExtension/MapleBarWidgetExtension.xcodeproj/project.pbxproj",
    }:
        result = re.sub(r"\bCodexBarCore\b", MODULE_NEW, result)
    elif path == ".github/workflows/release-cli.yml":
        # The upstream CLI asset still ships the legacy bundle name. Only the
        # source produced by SwiftPM changes; preserve the external archive.
        for ext in ("bundle", "resources"):
            original_source = f'"$BIN_DIR/{RESOURCE_OLD}.{ext}"'
            if result.count(original_source) != 1:
                raise ValueError(f"Expected upstream resource source missing: {ext}")
            result = result.replace(original_source, f'"$BIN_DIR/{RESOURCE_NEW}.{ext}"')
    elif path == "Scripts/regenerate-provider-manifests.sh":
        generated_import = "import CodexBarCore\n"
        if result.count(generated_import) != 1:
            raise ValueError("Expected one generated manifest import")
        result = result.replace(generated_import, "import MapleBarCore\n")
    elif path.endswith(".swift"):
        result = IMPORT.sub(lambda m: m.group(1) + MODULE_NEW, result)
        result = CONDITIONAL.sub(lambda m: m.group(1) + MODULE_NEW, result)
        result = QUALIFIED.sub(MODULE_NEW, result)

    if path in RESOURCE_CONSUMERS:
        result = result.replace(RESOURCE_OLD, RESOURCE_NEW)
    if path == "Sources/CodexBarCore/CodexBarCoreResources.swift":
        before = f'let names = ["{RESOURCE_OLD}", "{RESOURCE_NEW}"]'
        after = f'let names = ["{RESOURCE_NEW}", "{RESOURCE_OLD}"]'
        if result.count(before) != 1:
            raise ValueError("Core resolver was not in the verified dual-name state")
        result = result.replace(before, after)
    return result


def planned_changes(root: Path) -> dict[str, tuple[str, str]]:
    paths = git(root, "ls-files", "-z").split("\0")
    changes = {}
    for path in paths:
        if not path:
            continue
        file = root / path
        if file.is_symlink() or not file.is_file():
            continue
        if path not in SPECIAL_MANIFESTS | RESOURCE_CONSUMERS and not path.endswith(".swift"):
            continue
        try:
            before = file.read_text(encoding="utf-8")
        except UnicodeDecodeError as exc:
            raise ValueError(f"Non-UTF8 source in migration scope: {path}") from exc
        after = rewrite(path, before)
        if before != after:
            changes[path] = before, after

    required = SPECIAL_MANIFESTS | RESOURCE_CONSUMERS | {
        "Sources/CodexBarCore/CodexBarCoreResources.swift"
    }
    missing = required - set(paths)
    if missing:
        raise ValueError(f"Required tracked files missing: {sorted(missing)}")
    for item in ("Package.swift", "WidgetExtension/project.yml",
                 "WidgetExtension/MapleBarWidgetExtension.xcodeproj/project.pbxproj",
                 "Scripts/package_app.sh", "Sources/CodexBarCore/CodexBarCoreResources.swift"):
        if item not in changes:
            raise ValueError(f"Expected migration contract unchanged: {item}")
    return changes


def make_patch(changes: dict[str, tuple[str, str]]) -> str:
    return "".join(
        "".join(difflib.unified_diff(
            old.splitlines(keepends=True),
            new.splitlines(keepends=True),
            fromfile=f"a/{name}",
            tofile=f"b/{name}",
        ))
        for name, (old, new) in sorted(changes.items())
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true",
                        help="Apply proposed edits in a clean PR checkout only")
    parser.add_argument("--show", type=int, default=12, help="List up to N changed paths")
    args = parser.parse_args()
    if args.show < 0:
        parser.error("--show must not be negative")
    try:
        root = Path(git(ROOT, "rev-parse", "--show-toplevel").strip())
        if root != ROOT.resolve():
            raise ValueError("Script must run from its own repository checkout")
        changes = planned_changes(root)
        print(f"Planned core rename: {len(changes)} tracked files")
        for name in sorted(changes)[: args.show]:
            print(f"  {name}")
        if not args.apply:
            print("DRY RUN: no files changed. Review this plan before --apply.")
            return 0
        branch = git(root, "branch", "--show-current").strip()
        if branch != EXPECTED_BRANCH:
            raise ValueError(f"Refusing to apply on branch {branch!r}; expected {EXPECTED_BRANCH!r}")
        if git(root, "status", "--porcelain", "--untracked-files=no").strip():
            raise ValueError("Refusing to apply: tracked worktree changes already exist")
        patch = make_patch(changes)
        subprocess.run(["git", "-C", str(root), "apply", "--check", "-"],
                       input=patch, text=True, check=True)
        subprocess.run(["git", "-C", str(root), "apply", "-"],
                       input=patch, text=True, check=True)
        print(f"APPLIED: {len(changes)} tracked files. No commit or push performed.")
        print("Run swift build and targeted/full tests before committing.")
        return 0
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"Migration refused: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

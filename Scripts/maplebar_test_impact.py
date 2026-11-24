#!/usr/bin/env python3
"""Advisory test-impact analysis from SwiftPM's declared target graph.

This is a development aid, not a release gate. Dynamic file access and implicit
runtime dependencies are not proven by SwiftPM's graph.
"""
import argparse
import json
import sys
from pathlib import Path, PurePosixPath
import re
import subprocess


def plan_tests(package, changed_paths):
    targets = {target["name"]: target for target in package["targets"]}
    tests = {name for name, target in targets.items() if target["type"] == "test"}

    def full(reason):
        return {"mode": "full", "testTargets": sorted(tests), "reason": reason}

    if not tests or not changed_paths:
        return full("No verified target inventory or changed paths")
    roots = {}
    for name, target in targets.items():
        default = "Tests" if target["type"] == "test" else "Sources"
        root = PurePosixPath(target.get("path") or f"{default}/{name}")
        if root.is_absolute() or not root.parts or ".." in root.parts:
            return full("Unrecognized target root")
        roots[name] = root
    affected = set()
    for raw in changed_paths:
        # The release number is packaging metadata; it is not a proof that
        # any tests may be skipped. All other unclassified paths force full.
        if raw == "version.env":
            continue
        path = PurePosixPath(raw)
        if path.is_absolute() or ".." in path.parts:
            return full("Unrecognized changed path")
        owners = [name for name, root in roots.items() if path.is_relative_to(root)]
        if not owners:
            return full("Shared or unclassified files changed")
        depth = max(len(roots[name].parts) for name in owners)
        for name in owners:
            if len(roots[name].parts) != depth:
                continue
            relative = path.relative_to(roots[name])
            if any(relative.is_relative_to(PurePosixPath(excluded))
                   for excluded in targets[name].get("exclude", [])):
                return full("Excluded or indirectly consumed file changed")
            affected.add(name)
    if not affected:
        return full("Only release metadata changed")
    edges = {}
    for name, target in targets.items():
        dependencies = set()
        for dependency in target.get("dependencies", []):
            if len(dependency) != 1:
                return full("Unknown dependency encoding")
            kind, value = next(iter(dependency.items()))
            if kind == "product":
                # External dependencies are pinned; manifest/lockfile changes
                # are unclassified above and always trigger full analysis.
                continue
            if kind not in ("target", "byName") or not isinstance(value, list) or not value or value[0] not in targets:
                return full("Unresolved target dependency")
            dependencies.add(value[0])
        edges[name] = dependencies
    while True:
        expanded = affected | {name for name, deps in edges.items() if deps & affected}
        if expanded == affected:
            break
        affected = expanded
    selected = sorted(tests & affected)
    if not selected or len(selected) == len(tests):
        return full("All or no test targets are affected by declared dependencies")
    return {"mode": "advisory", "testTargets": selected,
            "reason": "Declared target dependencies only; release still requires all tests",
            "filter": "^(" + "|".join(re.escape(name) for name in selected) + r")\."}


def partition_selections(selections, targets):
    """Select whole discovered test modules; never silently accept an absent target."""
    wanted = set(targets)
    if not wanted or any(not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) for name in wanted):
        return [], list(selections)
    present = {selection.name.split(".", 1)[0] for selection in selections
               if "." in selection.name}
    if not wanted <= present or any("." not in selection.name for selection in selections):
        return [], list(selections)
    affected, remaining = [], []
    for selection in selections:
        (affected if selection.name.split(".", 1)[0] in wanted else remaining).append(selection)
    return affected, remaining


def impact_arguments(plan, mode):
    """Only pass well-formed advisory plans to the existing test harness."""
    if not isinstance(plan, dict) or plan.get("mode") != "advisory":
        return []
    targets = plan.get("testTargets")
    if not isinstance(targets, list) or not targets or any(
            not isinstance(name, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name)
            for name in targets):
        return []
    return ["--impact-mode", mode, *[part for name in sorted(set(targets))
                                    for part in ("--impact-target", name)]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="Full SHA of a verified baseline commit")
    parser.add_argument("--head", default="HEAD")
    parser.add_argument("--run", action="store_true", help="Run focused development tests (full fallback)")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.base) or (
            args.head != "HEAD" and not re.fullmatch(r"[0-9a-f]{40}", args.head)):
        parser.error("Use full Git commit SHAs (or HEAD for --head)")
    root = Path(__file__).resolve().parent.parent
    try:
        current = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, timeout=30).decode().strip()
        if args.head not in ("HEAD", current):
            raise ValueError("The manifest must belong to the selected HEAD")
        subprocess.check_call(["git", "merge-base", "--is-ancestor", args.base, current], cwd=root, timeout=30)
        changed = subprocess.check_output(
            ["git", "diff", "--name-only", "-z", "--no-renames", args.base, args.head, "--"],
            cwd=root, timeout=30).decode("utf-8").split("\0")
        package = json.loads(subprocess.check_output(
            ["swift", "package", "dump-package"], cwd=root, timeout=60))
        result = plan_tests(package, [path for path in changed if path])
        if subprocess.check_output(["git", "status", "--porcelain"], cwd=root, timeout=30):
            result = {"mode": "full", "testTargets": [], "reason": "Working tree has uncommitted changes"}
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        result = {"mode": "full", "testTargets": [], "reason": "Could not establish declared dependencies"}
    print(json.dumps(result, indent=2), flush=True)
    if args.run:
        return subprocess.call(["bash", str(root / "Scripts/test.sh"), "--direct-workers", "4",
                                *impact_arguments(result, "focused")], cwd=root)
    return 0


if __name__ == "__main__":
    sys.exit(main())

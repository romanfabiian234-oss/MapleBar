#!/usr/bin/env python3
"""One-time MapleBar 1.3.1 source identity migration. Never publishes or installs."""
import argparse
from collections import Counter
from pathlib import Path, PurePosixPath
import re
import subprocess

BASE = "57730b4b1fe2cf02201a2516b60213b47fea1ba5"
BRANCH = "feature/maplebar-identity-1.3.1"
MODULES = ("CodexBarCore", "CodexBarCLI", "CodexBarClaudeWatchdog", "CodexBarClaudeWebProbe",
           "CodexBarCostStoreCrashProbe", "CodexBarWidget", "CodexBarWidgetExtension",
           "CodexBarTests", "CodexBarPluginTests", "CodexBarLinuxTests", "CodexBarPackageTests")
ROOTS = tuple("Sources/" + name for name in MODULES if name.startswith("CodexBar") and not name.endswith("Tests")) + (
    "Sources/CodexBar", "Tests/CodexBarTests", "WidgetExtension/CodexBarWidgetExtension.xcodeproj")
TEXT = {".swift", ".sh", ".py", ".mjs", ".js", ".ts", ".json", ".yml", ".yaml", ".md", ".plist",
        ".pbxproj", ".xcscheme", ".xcworkspacedata", ".entitlements", ".command", ".strings", ".txt", ".pro"}
# Preserve upstream runtime identifiers and the negative isolation assertions.
LEGACY = re.compile(r'CodexBar\.app(?:/Contents/(?:Helpers/CodexBarCLI|MacOS/CodexBar|PlugIns/CodexBarWidget\.appex))?'
                    r'|com\.steipete\.[A-Za-z0-9_.-]+|steipete/CodexBar(?:\.git)?|CodexBarTeamID')
SYMBOL = re.compile(r'\bCodex(?:B|b)ar(?=[A-Z])[A-Za-z0-9_]*\b')
IMPORT = re.compile(r'(?m)^(\s*(?:@\w+\s+)*import\s+(?:(?:struct|class|enum|protocol|func|typealias|var|let)\s+)?)CodexBar\b')
MODULE = re.compile(r'\b(?:' + '|'.join(sorted(MODULES, key=len, reverse=True)) + r')\b')
# These scripts consume SwiftPM products rather than installed upstream executables.
PRODUCT_FILES = {"Scripts/package_app.sh", "Scripts/test_package_product_paths.sh", "Scripts/verify_packaged_app_launch.sh",
                 "Scripts/test_maplebar_preview_safety.py", "Scripts/release_artifacts.sh",
                 "Scripts/test_release_dsym_paths.sh", "Scripts/test_release_checksum.sh", ".github/workflows/ci.yml",
                 "Scripts/check-linux-cli-codex-cost-smoke.sh",
                 "Scripts/test_linux_cli_codex_cost_smoke.py", "Scripts/StoreStress/Package.swift"}


def maple(name):
    return name.replace("CodexBar", "MapleBar").replace("Codexbar", "MapleBar")


def renamed_path(path):
    for old in sorted(ROOTS, key=len, reverse=True):
        if path == old or path.startswith(old + "/"):
            path = maple(old) + path[len(old):]
            break
    p = PurePosixPath(path)
    if (p.suffix == ".swift" and p.parts[0] in {"Sources", "Tests", "TestsLinux", "TestsPlugin"}
            and "/Fixtures/" not in path and "/Vendored/" not in path):
        path = str(p.with_name(maple(p.name)))
    return path


def transform(path, value, filenames):
    # Only explicit source/build paths; external app paths and identifiers are never renamed.
    protected = []

    def hide(match):
        protected.append(match.group(0))
        return f"\x00LEGACY{len(protected) - 1}\x00"

    if "\x00" in value:
        raise ValueError(f"Unexpected NUL: {path}")
    value = LEGACY.sub(hide, value)
    for old in sorted(ROOTS, key=len, reverse=True):
        value = re.sub(re.escape(old) + r"(?=/|[\"'\s\x60]|$)", maple(old), value)
    for old, new in filenames.items():
        value = value.replace(old, new)
    value = value.replace("CodexBar_CodexBar", "MapleBar_MapleBar")
    if path == "Package.swift" or path == "Scripts/StoreStress/Package.swift":
        value = value.replace('"CodexBar"', '"MapleBar"')
        value = MODULE.sub(lambda m: maple(m.group()), value)
    elif path.startswith("WidgetExtension/"):
        value = MODULE.sub(lambda m: maple(m.group()), value)
        value = re.sub(r"\bCodexBar\b", "MapleBar", value)
    elif path.endswith(".swift"):
        value = value.replace('TestBuildProducts.executableURL(named: "CodexBarCLI")',
                              'TestBuildProducts.executableURL(named: "MapleBarCLI")')
        # Preserve old runtime strings for legacy CLI/widget fallback and stored widget kinds.
        value = re.sub(r"(?<=/)CodexBarCLI\b", hide, value)
        value = re.sub(r'"CodexBar[A-Za-z0-9_]*(?:\.appex)?"', hide, value)
        value = IMPORT.sub(r"\1MapleBar", value)
        value = re.sub(r"\bCodexBar\.(?=[A-Z])", "MapleBar.", value)
        value = SYMBOL.sub(lambda m: maple(m.group()), value)
        if path.endswith("/MapleBarIdentity.swift"):
            value = value.replace("/// The underlying CodexBar Swift modules stay named for source compatibility.",
                                  "/// Legacy CodexBar identity is retained only for compatibility.")
    elif path.startswith(("Scripts/", ".github/", "Integrations/", "bin/")) or path in {"Makefile", "START.command"}:
        # Keep historical upstream release names, but update module/test names and generated resource names.
        names = [name for name in MODULES if name != "CodexBarCLI"]
        value = re.sub(r"\b(?:" + "|".join(names) + r")\b", lambda m: maple(m.group()), value)
        if path in PRODUCT_FILES:
            value = re.sub(r"\bCodexBarCLI\b", "MapleBarCLI", value)
        if path == ".github/workflows/release-cli.yml":
            value = value.replace("--product CodexBarCLI", "--product MapleBarCLI")
            value = value.replace("$BIN_DIR/CodexBarCLI", "$BIN_DIR/MapleBarCLI")
            value = value.replace("steps.build.outputs.bin_dir }}/CodexBarCLI", "steps.build.outputs.bin_dir }}/MapleBarCLI")
        if path in {"Scripts/package_app.sh", "Scripts/test_package_product_paths.sh",
                    "Scripts/test_maplebar_preview_safety.py"}:
            # These exact forms are build outputs, not the upstream process/safety sentinels.
            value = re.sub(r'(?<=install_binary ")CodexBar(?=")|(?<=for name in )CodexBar\b'
                           r'|\bCodexBar(?=\.dSYM)|(?<=/bin_dir/)CodexBar\b', "MapleBar", value)
            if path == "Scripts/test_package_product_paths.sh":
                value = re.sub(r"\bCodexBar\b", "MapleBar", value)
    for index, original in enumerate(protected):
        value = value.replace(f"\x00LEGACY{index}\x00", original)
    return value


def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Apply to the clean identity migration branch")
    args = parser.parse_args()
    root = Path(git(Path.cwd(), "rev-parse", "--show-toplevel").decode().strip())
    if git(root, "branch", "--show-current").decode().strip() != BRANCH:
        raise SystemExit(f"Switch to {BRANCH} first")
    if git(root, "status", "--porcelain"):
        raise SystemExit("Refusing a dirty checkout; preserve existing changes first")
    tracked = git(root, "ls-files", "-z").decode().rstrip("\0").split("\0")
    if not (root / "Sources/CodexBarCore").is_dir() or not (root / "Package.swift").is_file():
        raise SystemExit("Expected unmigrated MapleBar source tree")
    if subprocess.call(["git", "merge-base", "--is-ancestor", BASE, "HEAD"], cwd=root):
        raise SystemExit("Unexpected baseline")
    preparation = set(git(root, "diff", "--name-only", BASE, "HEAD").decode().splitlines())
    if preparation - {"Scripts/migrate_maplebar_identity.py", "Scripts/test_migrate_maplebar_identity.py"}:
        raise SystemExit("Unexpected changes since the verified baseline")
    if (root / "version.env").read_text().strip() != "MARKETING_VERSION=1.3.0\nBUILD_NUMBER=187":
        raise SystemExit("Unexpected release baseline")
    moves = {path: renamed_path(path) for path in tracked if renamed_path(path) != path}
    destinations = [moves.get(path, path).casefold() for path in tracked]
    if len(set(destinations)) != len(destinations):
        raise SystemExit("Rename collision")
    filenames = {PurePosixPath(old).name: PurePosixPath(new).name for old, new in moves.items()
                 if PurePosixPath(old).name != PurePosixPath(new).name}
    edits = {}
    residual = Counter()
    for path in tracked:
        p = root / path
        if p.is_symlink() or not p.is_file() or p.name in {"migrate_maplebar_identity.py", "test_migrate_maplebar_identity.py"}:
            continue
        if "/Fixtures/" in path or path.startswith(("Sources/CQuickJS/", ".agents/")):
            continue
        if p.suffix not in TEXT and p.name not in {"Makefile", "AGENTS.md", ".gitignore"}:
            continue
        if p.name in {"LICENSE", "NOTICE", "CHANGELOG.md"} or "LICENSE" in p.name.upper() or "/Resources/" in path:
            continue
        old = p.read_bytes()
        try:
            source = old.decode("utf-8")
        except UnicodeDecodeError:
            continue
        if "\x00" in source:
            continue
        new = transform(path, source, filenames)
        if new != source:
            edits[path] = new.encode("utf-8")
        count = len(re.findall(r"Codex[Bb]ar", new))
        if count:
            residual[path] += count
    print(f"Planned: {len(edits)} edited files, {len(moves)} renamed paths")
    print(f"Remaining legacy-name references: {sum(residual.values())} in {len(residual)} files; review before release")
    for path, count in residual.most_common(12):
        print(f"  {count:5} {renamed_path(path)}")
    if not args.apply:
        return
    # Validate all paths before any write. No generated caches, keys, settings, or installed apps are touched.
    for old, new in moves.items():
        if (root / new).exists() or (root / new).is_symlink():
            raise SystemExit(f"Destination already exists: {new}")
        if (root / old).is_symlink():
            raise SystemExit(f"Refusing symlink rename: {old}")
    for path, content in edits.items():
        (root / path).write_bytes(content)
    for old, new in moves.items():
        destination = root / new
        destination.parent.mkdir(parents=True, exist_ok=True)
        (root / old).rename(destination)
    # Empty old paths can cause duplicate XcodeGen targets; remove only empty former parents.
    parents = {parent for old in moves for parent in (root / old).parents if parent != root and root in parent.parents}
    for parent in sorted(parents, key=lambda p: len(p.parts), reverse=True):
        if parent.is_dir() and not any(parent.iterdir()):
            parent.rmdir()
    (root / "version.env").write_text("MARKETING_VERSION=1.3.1\nBUILD_NUMBER=188\n", encoding="utf-8")
    print("Migration applied to the working tree. Review git status/diff; run native checks before committing.")
    print("No commit, push, installation or release was performed.")


if __name__ == "__main__":
    main()

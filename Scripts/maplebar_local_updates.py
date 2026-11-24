#!/usr/bin/env python3
"""A user-owned, local MapleBar release worker. No AI service or hosted Actions are invoked."""
import argparse
import base64
import contextlib
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET

SOURCE = "romanfabiian234-oss/mausebot-bar"
UPDATES = "romanfabiian234-oss/maplebar-updates"
ORIGIN = f"https://github.com/{SOURCE}.git"
LABEL = "com.romanfabiian.maplebar.local-updates"
DEFAULT_ROOT = Path.home() / "Library/Application Support/MapleBar/Updates"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
RESOURCE_POLL_SECONDS = 60


class BuildDeferred(Exception):
    pass


def private_directory(path):
    path = Path(path)
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    stat = path.lstat()
    if path.is_symlink() or not path.is_dir() or stat.st_uid != os.getuid() or stat.st_mode & 0o077:
        raise ValueError("Builder directory must be owned by this user and have mode 0700")
    return path


def atomic_bytes(path, data):
    temporary = path.with_name(path.name + ".tmp")
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    temporary.replace(path)


def atomic_json(path, value):
    atomic_bytes(path, json.dumps(value, indent=2).encode())


def read_json(path, default=None):
    if path.is_symlink():
        raise ValueError("Builder state must not be a symlink")
    if not path.exists():
        return default
    if path.is_symlink() or path.stat().st_size > 1024 * 1024:
        raise ValueError("Unsafe builder state file")
    return json.loads(path.read_text())


def capture(arguments, cwd=None, env=None, timeout=120):
    result = subprocess.run([str(a) for a in arguments], cwd=cwd, env=env, text=True,
                            capture_output=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError(f"{Path(str(arguments[0])).name} failed; {result.stderr[-1200:]}")
    return result.stdout.strip()


def module(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


def version_info(path):
    if path.stat().st_size > 4096:
        raise ValueError("Version metadata is too large")
    values = {}
    for line in path.read_text().splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        key, separator, value = line.partition("=")
        if not separator or key not in ("MARKETING_VERSION", "BUILD_NUMBER") or key in values:
            raise ValueError("Unexpected or repeated version metadata")
        values[key] = value
    version = values.get("MARKETING_VERSION", "")
    build = values.get("BUILD_NUMBER", "")
    if not re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", version) or not re.fullmatch(r"[1-9]\d{0,9}", build):
        raise ValueError("A stable version and positive, increasing build number are required")
    return version, int(build)


def native_architecture():
    probe = subprocess.run(["/usr/sbin/sysctl", "-n", "hw.optional.arm64"],
                           capture_output=True, text=True, timeout=10)
    value = "arm64" if probe.returncode == 0 and probe.stdout.strip() == "1" else platform.machine()
    if value not in ("arm64", "x86_64"):
        raise ValueError("Unsupported build architecture")
    return value


def dependency_path(gh, node):
    # launchd has a minimal PATH; every script must use the interpreter chosen during setup.
    return ":".join(dict.fromkeys([str(Path(sys.executable).parent), str(Path(gh).parent),
                                  str(Path(node).parent), "/usr/bin", "/bin", "/usr/sbin", "/sbin"]))


def feed_builds(data):
    if len(data) > 1024 * 1024 or b"\0" in data or b"<!DOCTYPE" in data.upper() or b"<!ENTITY" in data.upper():
        raise ValueError("Unsafe appcast")
    root = ET.fromstring(data)
    if root.tag != "rss" or root.find("channel") is None:
        raise ValueError("Invalid appcast")
    builds = []
    for item in root.findall("channel/item"):
        versions = item.findall(f"{{{SPARKLE}}}version")
        if len(versions) != 1 or not re.fullmatch(r"[1-9]\d{0,9}", versions[0].text or ""):
            raise ValueError("Appcast has an invalid build number")
        builds.append(int(versions[0].text))
    return builds


def verified_feed_builds(root, data, known_build):
    builds = feed_builds(data)
    if builds:
        path = root / "remote-appcast.xml"
        atomic_bytes(path, data)
        capture([root / "sign_update", "--ed-key-file", root / "signing-key", "--verify", path])
    elif known_build:
        raise ValueError("A previously published feed cannot become an unsigned empty bootstrap")
    return builds


def defer_for_power(power, thermal, allow_battery=False):
    if thermal < 0 or thermal >= 2:
        return True
    source = power.splitlines()[0] if power.splitlines() else ""
    if "AC Power" in source:
        return False
    if not allow_battery or "Battery Power" not in source:
        return True
    percentages = [int(value) for value in re.findall(r"(?<!\d)(\d{1,3})%;", power)]
    return not percentages or any(value > 100 for value in percentages) or min(percentages) <= 50


def build_jobs(power, thermal, cpu_count):
    # Limit parallel compiler tasks, not the verified four-worker test inventory.
    cores = max(1, cpu_count or 2)
    on_ac = "AC Power" in (power.splitlines() or [""])[0]
    cap = 6 if on_ac and thermal == 0 else 3
    if thermal != 0:
        cap = 2
    return min(cap, max(1, cores // 2))


def dependency_context(checkout):
    """Return a bounded fingerprint of resolved dependencies, or disable reuse."""
    build = checkout / ".build"
    workspace = build / "workspace-state.json"
    checkouts = build / "checkouts"
    artifacts = build / "artifacts"
    try:
        if any(path.is_symlink() for path in (build, workspace, checkouts, artifacts)):
            return None
        if not workspace.is_file() or not checkouts.is_dir() or not artifacts.is_dir():
            return None
        if workspace.stat().st_size > 1024 * 1024:
            return None
        digest = hashlib.sha256(workspace.read_bytes())
        for dependency in sorted(checkouts.iterdir()):
            if dependency.is_symlink() or not dependency.is_dir():
                return None
            head = capture(["git", "rev-parse", "HEAD"], dependency, timeout=15)
            status = capture(["git", "status", "--porcelain", "--untracked-files=all"], dependency, timeout=15)
            if any(line.startswith("??") for line in status.splitlines()):
                return None
            patch = subprocess.check_output(["git", "diff", "--binary", "HEAD", "--"], cwd=dependency, timeout=15)
            digest.update(json.dumps([dependency.name, head, status]).encode())
            digest.update(patch)
        # Sparkle is a binary dependency. Detect changed cache bytes, not just a new lockfile.
        remaining = 256 * 1024 * 1024
        for path in sorted(artifacts.rglob("*")):
            digest.update(str(path.relative_to(artifacts)).encode() + b"\0")
            if path.is_symlink():
                digest.update(os.readlink(path).encode() + b"\0")
            elif path.is_file():
                size = path.stat().st_size
                remaining -= size
                if remaining < 0:
                    return None
                with path.open("rb") as stream:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                        digest.update(chunk)
            elif not path.is_dir():
                return None
        return digest.hexdigest()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        return None


def validation_context(sha, fingerprint, env, dependencies=None):
    """Reuse completed gates only for the same source, worker and toolchain/environment."""
    try:
        commands = [
            ["xcodebuild", "-version"],
            ["xcrun", "--find", "swift"],
            ["swift", "--version"],
            ["xcrun", "--sdk", "macosx", "--show-sdk-path"],
            ["xcrun", "--sdk", "macosx", "--show-sdk-version"],
            ["sw_vers", "-buildVersion"],
            ["node", "--version"],
        ]
        versions = [capture(command, env=env, timeout=30) for command in commands]
    except (OSError, RuntimeError, subprocess.SubprocessError):
        return None
    if not all(versions):
        return None
    # Only a digest is persisted; never write environment values to the receipt.
    inputs = [sha, fingerprint, sys.executable, sys.version, versions, sorted(env.items()), dependencies]
    return hashlib.sha256(json.dumps(inputs, ensure_ascii=True).encode()).hexdigest()


def run_verified_checks(stage, checkout, sha, context, steps, log, resource_check, report, context_valid=lambda: True):
    """Checkpoint only successful non-artifact gates for an identical verification context."""
    path = stage / "checks.json"
    names = [name for name, _, _, _ in steps]
    try:
        previous = read_json(path, {})
    except (ValueError, OSError):
        previous = {}
    completed = previous.get("completed", []) if isinstance(previous, dict) and context is not None \
        and previous.get("context") == context else []
    if not isinstance(completed, list) or completed != names[:len(completed)]:
        completed = []
    reused = list(completed)
    for index, (name, arguments, environment, timeout) in enumerate(steps, 1):
        resource_check()
        report("testing", step=name, stepIndex=index, stepTotal=5,
               stepStartedAt=time.time(), completedChecks=list(completed), reusedChecks=reused)
        if name in reused:
            if not context_valid():
                atomic_json(path, {"context": None, "completed": []})
                raise ValueError("Dependency cache changed while reusing verification results")
            print(f"[MapleBar] {index}/5 {name}: verified result reused", flush=True)
            continue
        print(f"[MapleBar] {index}/5 {name}", flush=True)
        started = time.monotonic()
        run_step(arguments, checkout, environment, log, timeout, resource_check)
        if capture(["git", "status", "--porcelain"], checkout) or capture(["git", "rev-parse", "HEAD"], checkout) != sha:
            raise ValueError("Source changed during verification")
        completed.append(name)
        if context is not None:
            if context_valid():
                atomic_json(path, {"context": context, "completed": completed})
            else:
                # A cold resolution or changed cache invalidates prior checkpoint evidence.
                atomic_json(path, {"context": None, "completed": []})
                if reused:
                    raise ValueError("Dependency cache changed after reusing verification results")
                context = None
        print(f"[MapleBar] {name}: passed ({time.monotonic() - started:.1f}s)", flush=True)
    return completed


def run_step(arguments, checkout, env, log, timeout, resource_check=None):
    if resource_check:
        resource_check()
    process = subprocess.Popen(arguments, cwd=checkout, env=env, stdout=log,
                               stderr=subprocess.STDOUT, start_new_session=True)
    deadline = time.monotonic() + timeout
    try:
        while True:
            try:
                wait = min(RESOURCE_POLL_SECONDS, max(0, deadline - time.monotonic())) if resource_check else timeout
                code = process.wait(timeout=wait)
            except subprocess.TimeoutExpired:
                if resource_check is None or time.monotonic() >= deadline:
                    raise
                resource_check()
                continue
            if code:
                raise RuntimeError(f"{Path(arguments[0]).name} failed ({code}); see the private build log")
            return
    except BaseException:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
        raise


@contextlib.contextmanager
def exclusive(root):
    descriptor = os.open(root / "worker.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(descriptor)


def pipeline_hash(root):
    digest = hashlib.sha256()
    for name in ["runner.py", "artifact.py", "feed.py", "keys-tool", "sign_update"]:
        digest.update((root / name).read_bytes())
    return digest.hexdigest()


def run_worker(root, force=False):
    root = private_directory(root)
    with exclusive(root):
        config = read_json(root / "config.json")
        if not config or config["source"] != SOURCE or config["updates"] != UPDATES:
            raise ValueError("Builder is not configured for MapleBar")
        os.environ["PATH"] = config["path"]
        os.environ["GH_PROMPT_DISABLED"] = "1"
        os.environ["GIT_TERMINAL_PROMPT"] = "0"
        os.environ.pop("GH_DEBUG", None)
        state = read_json(root / "status.json", {})
        status = dict(state)

        def report(phase, **fields):
            status.update(phase=phase, updatedAt=time.time(), **fields)
            atomic_json(root / "status.json", status)

        try:
            public_key = capture([root / "keys-tool", "public", root / "signing-key"])
            if public_key != config["publicKey"]:
                raise ValueError("Signing key changed; automatic key rotation is refused")
            git = ["git", "-c", "credential.helper=", "-c",
                   "credential.helper=!" + shlex.quote(config["gh"]) + " auth git-credential"]
            checkout = root / "source"
            if not checkout.exists():
                report("cloning")
                with tempfile.TemporaryDirectory(prefix=".clone-", dir=root) as temporary:
                    candidate = Path(temporary) / "source"
                    capture([*git, "clone", "--filter=blob:none", "--single-branch", "--branch", "main", ORIGIN, candidate],
                            timeout=600)
                    candidate.rename(checkout)
            if capture(["git", "remote", "get-url", "origin"], checkout) != ORIGIN:
                raise ValueError("Unexpected builder source repository")
            if capture(["git", "status", "--porcelain"], checkout):
                raise ValueError("Builder checkout has local edits; preserving them and stopping")
            capture([*git, "fetch", "origin", "main"], checkout)
            capture(["git", "switch", "main"], checkout)
            capture(["git", "merge", "--ff-only", "origin/main"], checkout)
            sha = capture(["git", "rev-parse", "HEAD"], checkout)
            version, build = version_info(checkout / "version.env")
            report("checking", sourceCommit=sha, version=version, build=build, step=None,
                   stepIndex=0, stepTotal=5, completedChecks=[], reusedChecks=[], buildJobs=None, testImpact=None)
            feedlib = module(root / "feed.py", "maplebar_feed")
            artifact = module(root / "artifact.py", "maplebar_artifact")
            target = feedlib.gh_json(f"repos/{UPDATES}", None)
            if target["private"] is not False or target["default_branch"] != "main":
                raise ValueError("Updates repository must be public, binary-only and use main")
            feed = feedlib.gh_json(f"repos/{UPDATES}/contents/appcast.xml?ref=main", None)
            original = base64.b64decode(feed["content"], validate=False)
            builds = verified_feed_builds(root, original, state.get("publishedBuild", 0))
            previous_build = max([state.get("publishedBuild", 0), *builds])
            if build <= previous_build:
                report("up-to-date", publishedBuild=previous_build, error=None)
                return
            stage = private_directory(root / "releases" / f"{build}-{sha[:12]}")
            if not force and state.get("failedCommit") == sha and time.time() - state.get("failedAt", 0) < 3600:
                report("retry-later")
                return
            def check_resources():
                if defer_for_power(capture(["pmset", "-g", "batt"]),
                                   int(capture([root / "keys-tool", "thermal"])),
                                   config.get("allowBatteryBuilds") is True):
                    raise BuildDeferred()

            check_resources()
            architecture = native_architecture()
            if architecture != config["architecture"]:
                raise ValueError("The release channel belongs to another Mac architecture")
            receipt_path = stage / "verified.json"
            info = read_json(receipt_path)
            fingerprint = pipeline_hash(root)
            expected_gates = ["make check", "full-tests-workers-4", "release-policy", "package-smoke", "sparkle-install"]
            if info:
                expected = {"sourceCommit": sha, "pipeline": fingerprint, "publicKey": public_key,
                            "version": version, "build": build, "tag": f"maplebar-v{version}",
                            "architecture": architecture, "gates": expected_gates,
                            "archive": f"MapleBar-macos-{architecture}-{version}.zip"}
                if any(type(info.get(k)) is not type(v) or info.get(k) != v for k, v in expected.items()):
                    raise ValueError("Prepared release does not match the source, gates and trusted builder")
            if not info:
                if shutil.disk_usage(root).free < 8 * 1024 ** 3:
                    report("deferred-storage", error="At least 8 GiB free is required before a new local build")
                    return
                report("testing")
                env = {k: v for k, v in os.environ.items()
                       if not k.startswith(("GH_", "GITHUB_", "MAPLEBAR_", "CODEXBAR_"))}
                env["GIT_TERMINAL_PROMPT"] = "0"
                jobs = build_jobs(capture(["pmset", "-g", "batt"]),
                                  int(capture([root / "keys-tool", "thermal"])), os.cpu_count())
                test_env = dict(env, MAPLEBAR_LOCAL_BUILD_JOBS=str(jobs))
                package_env = dict(test_env, CODEXBAR_SIGNING="adhoc", MAPLEBAR_LOCAL_UPDATES="1",
                                   MAPLEBAR_SPARKLE_PUBLIC_KEY=public_key, ARCHES=architecture)
                dependencies = dependency_context(checkout)
                context = validation_context(sha, fingerprint, test_env, dependencies) if dependencies else None
                impact = {"mode": "full", "testTargets": [], "reason": "No verified baseline"}
                baseline = state.get("publishedCommit")
                if isinstance(baseline, str) and re.fullmatch(r"[0-9a-f]{40}", baseline):
                    try:
                        impact = json.loads(capture([sys.executable, "Scripts/maplebar_test_impact.py",
                                                     baseline, "--head", sha], checkout, env, timeout=120))
                    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
                        impact = {"mode": "full", "testTargets": [], "reason": "Impact analysis unavailable"}
                report("testing", buildJobs=jobs, testImpact=impact)
                # Publication keeps the full release gate. Shadow mode measures candidate exclusions.
                shadow_args = []
                if isinstance(impact, dict) and impact.get("mode") == "advisory":
                    targets = impact.get("testTargets")
                    if isinstance(targets, list) and targets and all(
                            isinstance(name, str) and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) for name in targets):
                        shadow_args = ["--impact-mode", "shadow", *[part for name in sorted(set(targets))
                                       for part in ("--impact-target", name)]]
                steps = [
                    ("make check", ["make", "check"], env, 3600),
                    ("full-tests-workers-4", ["./Scripts/test.sh", "--direct-workers", "4", *shadow_args], test_env, 14400),
                    ("release-policy", [sys.executable, "-m", "unittest", "discover", "-s",
                                        ".github/scripts", "-p", "test_*.py"], env, 600),
                ]
                log_path = stage / "build.log"
                descriptor = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW, 0o600)
                with os.fdopen(descriptor, "w") as log:
                    completed = run_verified_checks(
                        stage, checkout, sha, context, steps, log, check_resources, report,
                        context_valid=lambda: dependency_context(checkout) == dependencies)
                    report("building", step="package-smoke", stepIndex=4, stepStartedAt=time.time(),
                           completedChecks=completed)
                    print("[MapleBar] 4/5 package and verify the application", flush=True)
                    run_step(["./Scripts/package_app.sh", "release"], checkout, package_env, log, 7200, check_resources)
                    report("building", step="sparkle-install", stepIndex=5, stepStartedAt=time.time(),
                           completedChecks=[*completed, "package-smoke"])
                    print("[MapleBar] 5/5 verify Sparkle installation", flush=True)
                    run_step([sys.executable, "Scripts/test_maplebar_sparkle_install.py"], checkout, env, log, 600, check_resources)
                    report("building", completedChecks=expected_gates)
                if status.get("reusedChecks") and dependency_context(checkout) != dependencies:
                    atomic_json(stage / "checks.json", {"context": None, "completed": []})
                    raise ValueError("Dependency cache changed during packaging after verification reuse")
                if capture(["git", "status", "--porcelain"], checkout) or capture(["git", "rev-parse", "HEAD"], checkout) != sha:
                    raise ValueError("Source changed while it was being verified")
                artifact.validate_app(checkout / "MapleBar.app", version, build, public_key, sha, architecture)
                name = f"MapleBar-macos-{architecture}-{version}.zip"
                archive = stage / name
                if archive.is_symlink():
                    raise ValueError("Archive path must not be a symlink")
                capture(["ditto", "-c", "-k", "--keepParent", "--sequesterRsrc", checkout / "MapleBar.app", archive])
                signature = capture([root / "sign_update", "--ed-key-file", root / "signing-key", "-p", archive])
                info = {"version": version, "build": build, "tag": f"maplebar-v{version}", "archive": name,
                        "sourceCommit": sha, "pipeline": fingerprint, "publicKey": public_key, "architecture": architecture,
                        "length": archive.stat().st_size, "sha256": feedlib.sha256_file(archive), "signature": signature,
                        "gates": expected_gates}
                atomic_json(receipt_path, info)
                # The verified ZIP retains the complete bundle. Do not leave an extra registered app copy.
                generated_app = checkout / "MapleBar.app"
                subprocess.run([
                    "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                    "-u", str(generated_app)], capture_output=True, timeout=15)
                shutil.rmtree(generated_app)
            archive = stage / info["archive"]
            if archive.is_symlink() or archive.parent != stage or not archive.is_file():
                raise ValueError("Unsafe prepared archive path")
            capture([root / "sign_update", "--ed-key-file", root / "signing-key", "--verify", archive, info["signature"]])
            latest = feedlib.gh_json(f"repos/{SOURCE}/branches/main", None)["commit"]["sha"]
            if latest != sha:
                report("superseded")
                return
            candidate = stage / "appcast.xml"
            atomic_bytes(candidate, feedlib.appcast_with(original, info))
            capture([root / "sign_update", "--ed-key-file", root / "signing-key", candidate])
            capture([root / "sign_update", "--ed-key-file", root / "signing-key", "--verify", candidate])
            report("publishing", step=None, completedChecks=expected_gates)
            print(f"[MapleBar] Publishing {version} (build {build})", flush=True)
            feedlib.publish_verified_artifact(
                archive, info, candidate.read_bytes(), feed,
                notes=f"Ed25519-signed local Mac build. Source commit {sha[:12]}. No paid Actions or notarization.")
            report("published", publishedBuild=build, publishedCommit=sha, error=None, failedCommit=None)
            print(f"[MapleBar] Published {version} (build {build})", flush=True)
        except BuildDeferred:
            report("deferred-power-or-heat", error=None)
        except Exception as error:
            report("failed", error=str(error)[:1600], failedCommit=status.get("sourceCommit"), failedAt=time.time())
            raise


def setup(root, start, battery_builds=None):
    source = Path(__file__).resolve().parent.parent
    root = private_directory(root)
    with exclusive(root):
        previous = read_json(root / "config.json")
        if previous and not (root / "signing-key").is_file():
            raise ValueError("Signing key is missing; restore its backup instead of generating a replacement")
        gh = shutil.which("gh")
        node = shutil.which("node")
        if not gh or not node or not Path("/Applications/Xcode.app").is_dir():
            raise ValueError("Install Xcode, Node.js and GitHub CLI before setup")
        signer = source / ".build/artifacts/sparkle/Sparkle/bin/sign_update"
        if not signer.is_file():
            raise ValueError("Resolve the pinned Sparkle SDK by building MapleBar first")
        for original, name in [(Path(__file__).resolve(), "runner.py"),
                               (source / ".github/scripts/maplebar_updates.py", "feed.py"),
                               (source / "Scripts/local-updates/artifact.py", "artifact.py"),
                               (source / "Scripts/local-updates/keys.swift", "keys.swift"), (signer, "sign_update")]:
            target = root / name
            if target.is_symlink():
                raise ValueError("Builder helper must not be a symlink")
            shutil.copyfile(original, target)
            target.chmod(0o700 if name == "sign_update" else 0o600)
        capture(["swiftc", "-O", root / "keys.swift", "-o", root / "keys-tool"])
        (root / "keys-tool").chmod(0o700)
        public_key = capture([root / "keys-tool", "public" if previous else "generate", root / "signing-key"])
        if previous and previous["publicKey"] != public_key:
            raise ValueError("Refusing to replace the channel signing key")
        path = dependency_path(gh, node)
        atomic_json(root / "config.json", {"source": SOURCE, "updates": UPDATES, "publicKey": public_key,
                                          "gh": gh, "path": path, "python": sys.executable,
                                          "architecture": native_architecture(),
                                          "allowBatteryBuilds": (previous or {}).get("allowBatteryBuilds", False)
                                          if battery_builds is None else battery_builds})
        plist = root / "LaunchAgent.plist"
        definition = {"Label": LABEL, "ProgramArguments": [sys.executable, str(root / "runner.py"), "run", "--root", str(root)],
                      "RunAtLoad": True, "StartInterval": 900, "ProcessType": "Standard", "Nice": 10, "Umask": 0o077,
                      "StandardOutPath": str(root / "worker.log"), "StandardErrorPath": str(root / "worker.log")}
        if plist.is_symlink():
            raise ValueError("LaunchAgent definition must not be a symlink")
        descriptor = os.open(plist, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
        with os.fdopen(descriptor, "wb") as stream:
            plistlib.dump(definition, stream)
    if start:
        start_agent(root)
    print("Configured MapleBar local builder. Public key:", public_key)


def start_agent(root):
    root = private_directory(root)
    config = read_json(root / "config.json")
    if not config or capture([root / "keys-tool", "public", root / "signing-key"]) != config["publicKey"]:
        raise ValueError("Configure a matching signing key before enabling the worker")
    staged = root / "LaunchAgent.plist"
    definition = plistlib.loads(staged.read_bytes())
    expected_arguments = [config["python"], str(root / "runner.py"), "run", "--root", str(root)]
    if definition.get("Label") != LABEL or definition.get("ProgramArguments") != expected_arguments:
        raise ValueError("Unexpected background worker definition")
    agents = Path.home() / "Library/LaunchAgents"
    agents.mkdir(parents=True, exist_ok=True)
    plist = agents / (LABEL + ".plist")
    if plist.is_symlink():
        raise ValueError("LaunchAgent definition must not be a symlink")
    shutil.copyfile(staged, plist)
    plist.chmod(0o600)
    subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}"], capture_output=True)
    capture(["launchctl", "bootstrap", f"gui/{os.getuid()}", plist])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["setup", "start", "run", "status", "stop"])
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    parser.add_argument("--no-start", action="store_true", help="Prepare setup without loading the LaunchAgent")
    parser.add_argument("--retry", action="store_true", help="Retry a failed source commit before its one-hour cooldown")
    power = parser.add_mutually_exclusive_group()
    power.add_argument("--allow-battery-above-50", dest="battery_builds", action="store_true", default=None)
    power.add_argument("--ac-only", dest="battery_builds", action="store_false")
    args = parser.parse_args()
    if args.battery_builds is not None and args.command != "setup":
        parser.error("Power preferences are configured with setup")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    if args.command == "setup":
        setup(args.root, not args.no_start, args.battery_builds)
    elif args.command == "start":
        start_agent(args.root)
    elif args.command == "run":
        run_worker(args.root, args.retry)
    elif args.command == "status":
        print(json.dumps(read_json(args.root / "status.json", {"phase": "not-started"}), ensure_ascii=False, indent=2))
    else:
        subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}"], check=True)


if __name__ == "__main__":
    main()

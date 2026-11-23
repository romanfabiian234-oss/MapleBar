#!/usr/bin/env python3
"""Signed macOS update handoff for the private MapleBar source and public binary feed."""
import base64
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

SOURCE = os.environ.get("GITHUB_REPOSITORY", "romanfabiian234-oss/mausebot-bar")
UPDATES = "romanfabiian234-oss/maplebar-updates"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
UPSTREAM_KEY = "AGCY8w5vHirVfGGDGc8Szc5iuOqupZSh9pMj/Qs67XI="
ET.register_namespace("sparkle", SPARKLE)


def run(*args, token=None, **kwargs):
    env = dict(os.environ)
    if token is not None:
        env["GH_TOKEN"] = token
    kwargs.setdefault("timeout", 120)
    return subprocess.check_output(args, text=True, env=env, **kwargs).strip()


def gh_json(path, token):
    return json.loads(run("gh", "api", path, token=token))


def version_info():
    values = dict(re.findall(
        r"^(MARKETING_VERSION|BUILD_NUMBER)=([^\n]+)$",
        Path("version.env").read_text(), re.M))
    version, build = values["MARKETING_VERSION"], values["BUILD_NUMBER"]
    assert re.fullmatch(r"\d+\.\d+\.\d+(?:-(?:alpha|beta|rc)\.\d+)?", version)
    assert re.fullmatch(r"[1-9]\d*", build)
    return version, int(build)


def release_tag(version):
    return f"maplebar-v{version}"


def archive_name(version):
    return f"MapleBar-macos-universal-{version}.zip"


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def assert_release_identity():
    key = os.environ.get("MAPLEBAR_SPARKLE_PUBLIC_KEY", "")
    assert key and key != UPSTREAM_KEY, "Set a new, fork-owned Sparkle public key"
    assert len(base64.b64decode(key, validate=True)) == 32, "Sparkle public key must be 32 bytes"
    bundle_id = os.environ.get("MAPLEBAR_BUNDLE_ID", "")
    assert bundle_id == "com.romanfabiian.maplebar", "MapleBar bundle ID mismatch"
    assert not bundle_id.startswith("com.steipete.codexbar"), "Do not reuse upstream bundle ID"
    assert os.environ.get("MAPLEBAR_APP_IDENTITY", "").startswith("Developer ID Application: ")
    assert os.environ.get("MAPLEBAR_APP_IDENTITY", "") != "Developer ID Application: Peter Steinberger (Y5PE65HELJ)"
    assert os.environ.get("MAPLEBAR_TEAM_ID", "") not in ("", "Y5PE65HELJ")
    return key, bundle_id


def validate():
    assert os.environ.get("GITHUB_REPOSITORY") == SOURCE, "Wrong source repository"
    version, _ = version_info()
    tag = os.environ["RELEASE_TAG"]
    assert tag == release_tag(version), "Tag must match version.env"
    sha = run("git", "rev-parse", f"{tag}^{{commit}}")
    token = os.environ["GH_TOKEN"]
    head = gh_json(f"repos/{SOURCE}/branches/main", token)["commit"]["sha"]
    assert head == sha, "Release tag must reference the latest main commit"
    checks = gh_json(
        f"repos/{SOURCE}/actions/workflows/ci.yml/runs"
        f"?event=push&branch=main&head_sha={sha}&per_page=100", token)
    assert any(r["head_sha"] == sha and r["conclusion"] == "success"
               for r in checks["workflow_runs"]), "Successful push CI on exact commit is required"
    print(f"Validated {tag} at {sha}")


def derive_public_key():
    swift = """
import Foundation
import CryptoKit
let data = Data(base64Encoded: ProcessInfo.processInfo.environment["SPARKLE_PRIVATE_KEY"]!)!
if data.count == 32 {
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: data)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    guard data.count == 96 else { fatalError("Invalid Sparkle key size") }
    print(data.suffix(32).base64EncodedString())
}
"""
    return run("swift", "-", input=swift)


def prepare():
    key, bundle_id = assert_release_identity()
    version, build = version_info()
    archive = Path("release-assets") / archive_name(version)
    archive.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        unpacked = Path(temp) / "unpacked"
        unpacked.mkdir()
        run("ditto", "-x", "-k", f"MapleBar-macos-universal-{version}.zip", str(unpacked))
        app = unpacked / "MapleBar.app"
        assert app.is_dir(), "Expected signed MapleBar.app missing"
        plist = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        assert plist["CFBundleIdentifier"] == bundle_id
        assert plist["CFBundleName"] == "MapleBar"
        assert plist["CFBundleVersion"] == str(build)
        assert plist["CFBundleShortVersionString"] == version
        assert plist["SUPublicEDKey"] == key
        assert plist["SUFeedURL"] == f"https://raw.githubusercontent.com/{UPDATES}/main/appcast.xml"
        assert plist["SUEnableAutomaticChecks"] and plist["SUAutomaticallyUpdate"]
        requirement = (
            "=anchor apple generic and certificate leaf[subject.OU] = "
            f'"{os.environ["MAPLEBAR_TEAM_ID"]}" and identifier "{bundle_id}"'
        )
        run("codesign", "--verify", "--deep", "--strict", "-R", requirement, str(app))
        run("spctl", "--assess", "--type", "execute", str(app))
        run("xcrun", "stapler", "validate", str(app))
        run("ditto", "--norsrc", "-c", "-k", "--keepParent", str(app), str(archive))
        assert derive_public_key() == key, "Sparkle private key does not match shipped app"
        signer = os.environ["SPARKLE_SIGN_UPDATE"]
        secret = Path(temp) / "sparkle.key"
        secret.write_text(os.environ["SPARKLE_PRIVATE_KEY"].strip() + "\n")
        secret.chmod(0o600)
        signed = run(signer, "--ed-key-file", str(secret), str(archive))
        match = re.search(r'sparkle:edSignature="([A-Za-z0-9+/=]+)"', signed)
        assert match, "Sparkle signer returned no Ed25519 signature"
        run(signer, "--ed-key-file", str(secret), "--verify", str(archive), match[1])
    metadata = {
        "version": version,
        "build": build,
        "tag": release_tag(version),
        "archive": archive.name,
        "length": archive.stat().st_size,
        "sha256": sha256_file(archive),
        "signature": match[1],
        "publicKey": key,
    }
    (archive.parent / "maplebar-update.json").write_text(json.dumps(metadata, indent=2) + "\n")
    print(f"Signed and verified MapleBar update {version} ({build})")


def appcast_with(previous, info):
    root = ET.fromstring(previous)
    channel = root.find("channel")
    assert root.tag == "rss" and channel is not None
    version_key = f"{{{SPARKLE}}}version"
    existing = [(int(n.text), item) for item in channel.findall("item")
                if (n := item.find(version_key)) is not None and n.text and n.text.isdecimal()]
    for old_build, old_item in existing:
        if old_build != info["build"]:
            continue
        enclosure = old_item.find("enclosure")
        expected_url = (
            f'https://github.com/{UPDATES}/releases/download/{info["tag"]}/{info["archive"]}')
        if (enclosure is not None
                and enclosure.get("url") == expected_url
                and enclosure.get(f"{{{SPARKLE}}}edSignature") == info["signature"]
                and enclosure.get("length") == str(info["length"])):
            return previous if isinstance(previous, bytes) else previous.encode()
        raise AssertionError("Existing build number has different signed contents")
    assert not existing or info["build"] > max(n for n, _ in existing), (
        "Build number must exceed every existing public Sparkle build")
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f'MapleBar {info["version"]}'
    ET.SubElement(item, "pubDate").text = dt.datetime.now(dt.timezone.utc).strftime(
        "%a, %d %b %Y %H:%M:%S +0000")
    ET.SubElement(item, version_key).text = str(info["build"])
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = info["version"]
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = "14.0"
    if "-" in info["version"]:
        ET.SubElement(item, f"{{{SPARKLE}}}channel").text = "beta"
    ET.SubElement(item, "enclosure", {
        "url": f'https://github.com/{UPDATES}/releases/download/{info["tag"]}/{info["archive"]}',
        "length": str(info["length"]),
        "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": info["signature"],
    })
    channel.insert(0, item)
    ET.indent(root)
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def publish_verified_artifact(archive, info, candidate, feed, token=None, notes="Signed MapleBar update."):
    """Publish only a previously verified archive, then atomically advance its feed."""
    if archive.name != info["archive"] or archive.stat().st_size != info["length"]:
        raise ValueError("Archive metadata mismatch")
    if sha256_file(archive) != info["sha256"]:
        raise ValueError("Archive changed after verification")
    # Release is published first: appcast never links to an asset that has not been uploaded.
    with tempfile.TemporaryDirectory() as tmp:
        existing = subprocess.run(
            ["gh", "release", "view", info["tag"], "--repo", UPDATES],
            env=dict(os.environ, **({"GH_TOKEN": token} if token else {})),
            capture_output=True, text=True, timeout=60)
        if existing.returncode != 0:
            command = ["gh", "release", "create", info["tag"], str(archive),
                       "--repo", UPDATES, "--target", "main", "--title",
                       f'MapleBar {info["version"]}', "--notes",
                       notes]
            if "-" in info["version"]:
                command.append("--prerelease")
            run(*command, token=token)
        run("gh", "release", "download", info["tag"], "--repo", UPDATES,
            "--pattern", archive.name, "--dir", tmp, token=token)
        downloaded = Path(tmp) / archive.name
        if not downloaded.is_file() or sha256_file(downloaded) != info["sha256"]:
            raise ValueError("Public release asset differs; refusing feed publication or overwrite")
    # GitHub Contents API uses the previous blob SHA as a concurrency guard.
    if candidate != base64.b64decode(feed["content"]):
        run("gh", "api", f"repos/{UPDATES}/contents/appcast.xml", "--method", "PUT",
            "-f", "branch=main", "-f", f"sha={feed['sha']}",
            "-f", f"message=chore: publish signed {info['tag']} update",
            "-f", "content=" + base64.b64encode(candidate).decode(), token=token)
    current = gh_json(f"repos/{UPDATES}/contents/appcast.xml?ref=main", token)
    if base64.b64decode(current["content"]) != candidate:
        raise ValueError("Published feed verification failed")


def publish():
    assert_release_identity()
    version, build = version_info()
    assert os.environ.get("GITHUB_REPOSITORY") == SOURCE
    assert os.environ["RELEASE_TAG"] == release_tag(version)
    source_sha = os.environ["RELEASE_SHA"]
    source_token = os.environ["GH_TOKEN"]
    updates_token = os.environ["MAPLEBAR_RELEASE_TOKEN"]
    assert gh_json(f"repos/{SOURCE}/branches/main", source_token)["commit"]["sha"] == source_sha, (
        "Main advanced after signing; do not publish a stale build")
    target = gh_json(f"repos/{UPDATES}", updates_token)
    assert target["private"] is False and target["default_branch"] == "main", (
        "The updates-only repository must be public and use main")
    directory = Path("release-assets")
    info = json.loads((directory / "maplebar-update.json").read_text())
    archive = directory / archive_name(version)
    assert info["version"] == version and info["build"] == build
    assert info["tag"] == release_tag(version) and info["archive"] == archive.name
    assert info["publicKey"] == os.environ["MAPLEBAR_SPARKLE_PUBLIC_KEY"]
    assert archive.stat().st_size == info["length"]
    assert sha256_file(archive) == info["sha256"]
    assert re.fullmatch(r"[A-Za-z0-9+/=]+", info["signature"])

    feed = gh_json(f"repos/{UPDATES}/contents/appcast.xml?ref=main", updates_token)
    original = base64.b64decode(feed["content"])
    candidate = appcast_with(original, info)
    publish_verified_artifact(
        archive, info, candidate, feed, updates_token,
        notes=f"Signed, notarized MapleBar {version}.")

    print(f"Published verified MapleBar {version} update to {UPDATES}")


if __name__ == "__main__":
    commands = {"validate": validate, "prepare": prepare, "publish": publish}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit("Usage: maplebar_updates.py validate|prepare|publish")
    commands[sys.argv[1]]()

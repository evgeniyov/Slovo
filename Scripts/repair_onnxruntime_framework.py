#!/usr/bin/env python3
"""Restores the symlinks of the onnxruntime static framework that sherpa-onnx pulls in.

The onnxruntime-libs release zip stores `Versions/Current`, the top-level binary,
`Headers` and `Resources` as plain copies instead of symlinks. Executables link it
fine, but Swift Build embeds the framework into test bundles, cannot resolve
`Versions/Current`, leaves it unsigned, and signing `SlovoCoreTests.xctest` then
fails with "code object is not signed at all".

The extracted copy lives in `.build/artifacts`, so this has to run again after
`swift package reset` or a fresh clone. It is idempotent; build.py runs it every time.

Usage: python3 Scripts/repair_onnxruntime_framework.py
"""

import hashlib
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ARTIFACTS_ROOT = ROOT / ".build" / "artifacts" / "onnxruntime-libs"
WORKSPACE_STATE = ROOT / ".build" / "workspace-state.json"
PACKAGE_MANIFEST = ROOT / ".build" / "checkouts" / "onnxruntime-libs" / "Package.swift"
MACOS_TARGETS = ("OnnxruntimeMacOS", "OnnxruntimeMacOSShared")
TOP_LEVEL = ["onnxruntime", "Headers", "Resources", "Modules"]
BROKEN_NESTED_LINKS = [
    Path("Versions/A/A"),
    Path("Versions/A/Headers/Headers"),
    Path("Versions/A/Resources/Resources"),
]


def remove(path: Path) -> None:
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)


def manifest_binary_targets() -> dict[str, tuple[str, str]]:
    if not PACKAGE_MANIFEST.is_file():
        return {}
    text = PACKAGE_MANIFEST.read_text(encoding="utf-8")
    pattern = re.compile(
        r'\.binaryTarget\(\s*name:\s*"([^"]+)",\s*url:\s*"([^"]+)",\s*checksum:\s*"([^"]+)"\s*\)',
        re.MULTILINE,
    )
    return {name: (url, checksum) for name, url, checksum in pattern.findall(text)}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def register_artifact(target_name: str, xcframework: Path, url: str, checksum: str) -> None:
    if not WORKSPACE_STATE.is_file():
        return
    state = json.loads(WORKSPACE_STATE.read_text(encoding="utf-8"))
    artifacts = state.get("object", {}).get("artifacts")
    if not isinstance(artifacts, list):
        return
    if any(a.get("packageRef", {}).get("identity") == "onnxruntime-libs" and a.get("targetName") == target_name for a in artifacts):
        return
    artifacts.append({
        "kind": {"xcframework": {}},
        "packageRef": {
            "identity": "onnxruntime-libs",
            "kind": "remoteSourceControl",
            "location": "https://github.com/csukuangfj/onnxruntime-libs",
            "name": "onnxruntime-libs",
        },
        "path": str(xcframework.resolve()),
        "source": {
            "checksum": checksum,
            "type": "remote",
            "url": url,
        },
        "targetName": target_name,
    })
    WORKSPACE_STATE.write_text(json.dumps(state, indent=2, sort_keys=True), encoding="utf-8")


def extract_pending_zips() -> None:
    """Extracts macOS xcframework zips that SwiftPM 6.4+ refused due to broken nested symlinks."""
    targets = manifest_binary_targets()
    for target_name in MACOS_TARGETS:
        target_dir = ARTIFACTS_ROOT / target_name
        if not target_dir.is_dir():
            continue
        xcframeworks = list(target_dir.glob("*.xcframework"))
        if xcframeworks:
            continue
        zips = sorted(target_dir.glob("*.zip"))
        if not zips or target_name not in targets:
            continue
        archive = zips[0]
        url, checksum = targets[target_name]
        actual = sha256_file(archive)
        if actual != checksum:
            print(f"skipped {archive}: checksum mismatch ({actual} != {checksum})", file=sys.stderr)
            continue
        subprocess.run(["unzip", "-q", "-o", str(archive), "-d", str(target_dir)], check=True)
        archive.unlink()
        extracted = sorted(target_dir.glob("*.xcframework"))
        if extracted:
            register_artifact(target_name, extracted[0], url, checksum)
            print(f"extracted {extracted[0].relative_to(ROOT)}")


def repair(framework: Path) -> bool:
    """Returns True when something was changed."""
    versions = framework / "Versions"
    version_a = versions / "A"
    current = versions / "Current"
    if not version_a.is_dir():
        print(f"skipped {framework}: no Versions/A", file=sys.stderr)
        return False

    changed = False
    for rel in BROKEN_NESTED_LINKS:
        nested = framework / rel
        if nested.is_symlink():
            nested.unlink()
            changed = True

    if not current.is_symlink():
        remove(current)
        current.symlink_to("A")
        changed = True

    for name in TOP_LEVEL:
        top = framework / name
        if top.is_symlink() or not top.exists():
            continue
        inside = version_a / name
        if inside.exists():
            remove(top)
        else:
            # Modules exists only at the top level; it moves into the version folder.
            shutil.move(str(top), str(inside))
        top.symlink_to(f"Versions/Current/{name}")
        changed = True
    return changed


def main() -> None:
    if not ARTIFACTS_ROOT.is_dir():
        return
    extract_pending_zips()
    for target_name in MACOS_TARGETS:
        target_dir = ARTIFACTS_ROOT / target_name
        if not target_dir.is_dir():
            continue
        for framework in sorted(target_dir.glob("*.xcframework/macos-*/onnxruntime.framework")):
            if repair(framework):
                print(f"repaired framework symlinks in {framework.relative_to(ROOT)}")


if __name__ == "__main__":
    main()

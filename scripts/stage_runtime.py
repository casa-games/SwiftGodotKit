"""Stage a receipt-verified engine. Keep the last good framework on failure."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import fcntl
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT.parent / "GodotApple"
GODOT = json.loads((NATIVE / "config/godot.json").read_text())
ENGINE = GODOT["revision"]
FRAMEWORK = "libgodot.xcframework"
SLICES = ("ios-arm64", "ios-arm64-simulator")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def build_receipt(folder=NATIVE / "build"):
    receipt = json.loads((folder / "libgodot.json").read_text())
    inputs = receipt["inputs"]
    if inputs["godot"]["revision"] != ENGINE:
        raise ValueError("Unexpected Godot engine revision")
    if inputs["godot"] != GODOT:
        raise ValueError("Stale Godot source configuration in the build receipt")
    expected = json.loads((NATIVE / "config/apple.json").read_text())
    if inputs.get("apple") != expected:
        raise ValueError("Stale Apple platform or toolchain in the build receipt")
    return receipt


def declarations(header):
    # The Swift shim uses an L prefix to avoid a second set of GDExtension types.
    return {line.replace("LGDExtension", "GDExtension") for line in header.read_text().splitlines()
            if line.startswith("LIBGODOT_API ")}


def verify(source, receipt):
    if source.is_symlink() or not source.is_dir():
        raise ValueError("Expected a regular framework directory")
    for platform in SLICES:
        if not (source / platform / "libgodotkit.a").stat().st_size:
            raise ValueError(f"Empty {platform} library")
    if not (source / "Info.plist").is_file():
        raise ValueError("Missing XCFramework Info.plist")
    paths = {}
    for path in source.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"Unexpected symbolic link in runtime: {path}")
        if path.is_file():
            if path.stat().st_nlink != 1:
                raise ValueError(f"Unexpected hard link in runtime: {path}")
            paths[path.relative_to(source).as_posix()] = path
        elif not path.is_dir():
            raise ValueError(f"Unexpected file type in runtime: {path}")
    # Hash the two large archives concurrently without caching by mtime.
    with ThreadPoolExecutor(max_workers=len(SLICES)) as pool:
        files = dict(zip(paths, pool.map(digest, paths.values()), strict=True))
    if files != receipt["files"]:
        raise ValueError("Runtime files differ from their GodotApple build receipt")
    shim = declarations(ROOT / "Sources/libgodot/libgodot.h")
    for platform in SLICES:
        if not shim or not shim <= declarations(source / platform / "Headers/libgodot.h"):
            raise ValueError(f"{platform} C interface differs from Kit declarations")


def stage(source, target, *, check=False):
    if source.is_symlink() or target.is_symlink():
        raise ValueError("Expected regular framework directories")
    receipt = build_receipt(source.parent)
    if check:
        verify(target, receipt)
        return "Verified"
    if target.exists():
        if not target.is_dir() or source.samefile(target):
            raise ValueError("Expected a separate staged framework directory")
        # Check both copies in parallel. A good staged copy must never
        # mask damage to the producer's shared artifact.
        with ThreadPoolExecutor(max_workers=1) as pool:
            staged = pool.submit(verify, target, receipt)
            verify(source, receipt)
            try:
                staged.result()
            except (ValueError, FileNotFoundError, NotADirectoryError):
                pass  # Replace stale bytes only after validating the candidate.
            else:
                return "Reused"
    with tempfile.TemporaryDirectory(dir=target.parent) as folder:
        candidate = Path(folder) / FRAMEWORK
        if sys.platform == "darwin":
            # cp -c clones on APFS and falls back to copying across volumes.
            subprocess.run(["/bin/cp", "-cRP", source.absolute(), candidate.absolute()], check=True)
        else:
            shutil.copytree(source, candidate, symlinks=True)
        verify(candidate, receipt)
        previous = Path(folder) / "previous"
        if target.exists():
            target.rename(previous)
        try:
            candidate.rename(target)
        except OSError:
            if previous.exists():
                previous.rename(target)
            raise
    return "Staged"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("framework", type=Path, nargs="?", default=NATIVE / "build" / FRAMEWORK)
    parser.add_argument("--check", action="store_true", help="Verify the installed copy without replacing it")
    args = parser.parse_args()
    try:
        (ROOT / "build").mkdir(exist_ok=True)
        with (ROOT / "build/stage-runtime.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_SH if args.check else fcntl.LOCK_EX)
            result = stage(args.framework, ROOT / FRAMEWORK, check=args.check)
    except (ValueError, KeyError, OSError, TypeError, subprocess.CalledProcessError) as error:
        parser.error(f"{error}. Build and verify GodotApple before staging.")
    print(f"{result} {FRAMEWORK} for {ENGINE[:9]}.")

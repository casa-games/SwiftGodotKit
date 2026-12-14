"""Stage a receipt-verified engine. Keep the last good framework on failure."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT.parent / "GodotApple"
ENGINE = json.loads((NATIVE / "config/godot.json").read_text())["revision"]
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
    files = {}
    for path in source.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"Unexpected symbolic link in runtime: {path}")
        if path.is_file():
            files[path.relative_to(source).as_posix()] = digest(path)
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
        return
    with tempfile.TemporaryDirectory(dir=target.parent) as folder:
        candidate = Path(folder) / FRAMEWORK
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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("framework", type=Path, nargs="?", default=NATIVE / "build" / FRAMEWORK)
    parser.add_argument("--check", action="store_true", help="Verify the installed copy without replacing it")
    args = parser.parse_args()
    try:
        stage(args.framework, ROOT / FRAMEWORK, check=args.check)
    except (ValueError, KeyError, OSError, TypeError) as error:
        parser.error(f"{error}. Build and verify GodotApple before staging.")
    print(f"{'Verified' if args.check else 'Staged'} {FRAMEWORK} for {ENGINE[:9]}.")

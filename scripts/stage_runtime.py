"""Stage a local, receipt-verified GodotApple runtime for SwiftPM."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ENGINE = "6b1d9928daae3867beddb1110a99468b4b09cf34"
FRAMEWORK = "libgodot.xcframework"


def digest(path):
    state = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            state.update(chunk)
    return state.hexdigest()


def verify(source, receipt):
    if receipt["inputs"]["godot"]["revision"] != ENGINE:
        raise ValueError("Expected the GodotApple 4.8 stable engine revision")
    for platform in ("ios-arm64", "ios-arm64-simulator"):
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


def stage(source, target):
    if source.is_symlink() or target.is_symlink():
        raise ValueError("Expected regular framework directories")
    receipt = json.loads((source.parent / "libgodot.json").read_text())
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
    parser.add_argument("framework", type=Path, nargs="?",
                        default=ROOT.parent / "GodotApple/build" / FRAMEWORK)
    args = parser.parse_args()
    try:
        stage(args.framework, ROOT / FRAMEWORK)
    except (ValueError, KeyError, OSError) as error:
        parser.error(f"{error}. Build and verify GodotApple before staging.")
    print(f"Staged {FRAMEWORK} for Godot 4.8 ({ENGINE[:9]}).")

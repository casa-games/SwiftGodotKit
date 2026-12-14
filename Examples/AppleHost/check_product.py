"""Catch a stale export, mismatched engine or mixed SwiftGodot providers."""
import json
import mmap
import plistlib
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parents[1]))
from scripts.stage_runtime import ENGINE, NATIVE


def check(app):
    pack = (app / "Signal.pck").read_bytes()
    if pack[:4] != b"GDPC" or struct.unpack_from("<III", pack, 8) != (4, 8, 0):
        raise ValueError("Expected a Godot 4.8.0 resource pack")
    if pack != (ROOT / ".build/Signal.pck").read_bytes():
        raise ValueError("Xcode bundled an outdated scene")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info["UIDeviceFamily"] != [1]:
        raise ValueError("The iPhone test unexpectedly targets another device family")
    executable = app / info["CFBundleExecutable"]
    debug = executable.with_suffix(".debug.dylib")
    with (debug if debug.is_file() else executable).open("rb") as stream:
        with mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as code:
            if code.find(ENGINE.encode()) < 0 or code.find(b"4.8.stable.custom_build") < 0:
                raise ValueError("Expected the GodotApple engine in the linked product")
    target = json.loads((NATIVE / "config/apple.json").read_text())["ios"]
    if info["MinimumOSVersion"] != target or info["DTSDKName"] != info["DTPlatformName"] + target:
        raise ValueError(f"Expected minimum and SDK {target}")


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]))
    except (KeyError, OSError, ValueError, struct.error) as error:
        sys.exit(f"AppleHost verification failed: {error}")
    print(f"Verified the embedded engine, SDK, target and Signal.pck in {sys.argv[1]}")

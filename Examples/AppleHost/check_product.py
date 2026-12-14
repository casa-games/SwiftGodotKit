"""Catch a stale export, mismatched engine or mixed SwiftGodot providers."""
import json
import mmap
import plistlib
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REVISION = b"6b1d9928daae3867beddb1110a99468b4b09cf34"
BINARY_PIN = "7d59d06139d9e63f02457974cdf29acd56c0f06c"


def check(app, mode):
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
            if code.find(REVISION) < 0 or code.find(b"4.8.stable.custom_build") < 0:
                raise ValueError("Expected the GodotApple engine in the linked product")
    lock = ROOT / "AppleHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    pins = {pin["identity"]: pin["state"] for pin in json.loads(lock.read_text())["pins"]}
    if mode == "binary":
        if pins.get("swiftgodotbinary", {}).get("revision") != BINARY_PIN:
            raise ValueError("Unexpected SwiftGodotBinary revision")
    elif mode == "source":
        if "swiftgodotbinary" in pins or "swift-syntax" not in pins:
            raise ValueError("Expected local bindings and their compiler dependencies")
    else:
        raise ValueError("Expected binary or source mode")


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]), sys.argv[2])
    except (KeyError, OSError, ValueError, struct.error) as error:
        sys.exit(f"AppleHost verification failed: {error}")
    print(f"Verified Godot 4.8, Signal.pck and {sys.argv[2]} bindings in {sys.argv[1]}")

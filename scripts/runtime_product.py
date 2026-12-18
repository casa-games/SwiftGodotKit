"""Check an exported pack and the native engine actually linked into an app."""
import argparse
import mmap
from pathlib import Path
import plistlib
import struct
import sys

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.stage_runtime import GODOT, ENGINE


def verify_pack(pack):
    series = GODOT["version"].partition("-")[0]
    components = tuple(map(int, series.split(".")))
    version = components + (0,) * (3 - len(components))
    with pack.open("rb") as stream:
        header = stream.read(20)
    if (len(header) != 20 or header[:4] != b"GDPC"
            or struct.unpack_from("<III", header, 8) != version):
        raise ValueError(f"Expected a Godot {series} resource pack at {pack}")


def verify_product(app, pack):
    verify_pack(pack)
    if (app / pack.name).read_bytes() != pack.read_bytes():
        raise ValueError(f"Xcode bundled an outdated {pack.name}")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    executable = app / info["CFBundleExecutable"]
    debug = executable.with_suffix(".debug.dylib")
    build = GODOT["version"].replace("-", ".") + ".custom_build"
    with (debug if debug.is_file() else executable).open("rb") as stream:
        with mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as code:
            if code.find(ENGINE.encode()) < 0 or code.find(build.encode()) < 0:
                raise ValueError(f"Expected the linked GodotApple engine {build}.{ENGINE[:9]}")
    return info


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pack", type=Path)
    parser.add_argument("--app", type=Path)
    args = parser.parse_args()
    try:
        if args.app:
            verify_product(args.app, args.pack)
        else:
            verify_pack(args.pack)
    except (KeyError, OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.error(str(error))

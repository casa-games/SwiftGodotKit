"""Catch a stale export, mismatched engine or mixed SwiftGodot providers."""
import json
import plistlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parents[1]))
from scripts.runtime_product import verify_product
from scripts.stage_runtime import NATIVE


def check(app):
    info = verify_product(app, ROOT / ".build/Signal.pck")
    if info["UIDeviceFamily"] != [1]:
        raise ValueError("The iPhone test unexpectedly targets another device family")
    target = json.loads((NATIVE / "config/apple.json").read_text())["ios"]
    if info["MinimumOSVersion"] != target or info["DTSDKName"] != info["DTPlatformName"] + target:
        raise ValueError(f"Expected minimum and SDK {target}")


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]))
    except (KeyError, OSError, ValueError, plistlib.InvalidFileException) as error:
        sys.exit(f"AppleHost verification failed: {error}")
    print(f"Verified the embedded engine, SDK, target and Signal.pck in {sys.argv[1]}")

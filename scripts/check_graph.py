"""Check the graph used by an Xcode build, including incremental builds."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.stage_runtime import FRAMEWORK, ROOT, SLICES, build_receipt, digest

SWIFT = ROOT.parent / "SwiftGodot"


def pins(lock):
    result = {}
    for pin in json.loads(lock.read_text())["pins"]:
        key = pin["identity"]
        if key in result or pin["kind"] != "remoteSourceControl":
            raise ValueError(f"Duplicate or invalid dependency {key}")
        result[key] = (pin["location"], pin["state"])
    if "swift-syntax" not in result or "swiftgodotbinary" in result:
        raise ValueError("Expected the source provider and its compiler dependencies")
    return result


def verify_dependencies(expected, package_dir, state):
    dependencies = state["dependencies"]
    if len(dependencies) != len(expected):
        raise ValueError("Unexpected number of Xcode dependencies")
    seen = set()
    for package in dependencies:
        ref = package["packageRef"]
        name = ref["identity"]
        actual = package["state"]["checkoutState"]
        if name in seen or (ref["location"], actual) != expected.get(name):
            raise ValueError(f"Xcode dependency differs from the approved graph: {name}")
        seen.add(name)
        directory = package_dir / "checkouts" / name
        if not directory.is_dir() or package["subpath"] != name:
            raise ValueError(f"Missing or unexpected checkout for {name}")
        revision = subprocess.check_output(["git", "-C", directory, "rev-parse", "HEAD"], text=True).strip()
        if actual["revision"] != revision:
            raise ValueError(f"Wrong working revision for {name}")
    artifacts = state["artifacts"]
    if len(artifacts) != 1 or Path(artifacts[0]["path"]).resolve() != ROOT / FRAMEWORK:
        raise ValueError("Expected only the staged local engine")
    if artifacts[0]["source"]["type"] != "local" or artifacts[0]["targetName"] != "ios_libgodot":
        raise ValueError("Unexpected engine provider")


def verify_log(log):
    # A previous binary may have been fetched from cache during resolution.
    # Only the final resolved graph and build must exclude that provider.
    marker = "Resolved source packages:"
    resolved = log.rpartition(marker)
    if not resolved[1] or "SwiftGodotBinary" in resolved[2]:
        raise ValueError("Missing final graph or competing bindings provider")
    for package in (SWIFT, ROOT):
        matches = re.findall(r"^  " + package.name + r": ([^\n]+)", resolved[2], re.M)
        if len(matches) != 1 or Path(matches[0].removesuffix(" @ local")).resolve() != package:
            raise ValueError(f"Unexpected source location for {package.name}")
    problem = re.search(r"(?im)^.*(?:\b(?:warning|error):|LLVM Profile Error:).*$", log)
    if problem:
        raise ValueError(f"Xcode diagnostic: {problem[0][:320]}")
    if not re.search(r"(?m)^\*\* (?:TEST )?BUILD SUCCEEDED \*\*$", log):
        raise ValueError("Missing successful Xcode build result")


def verify_product(derived, product, platform, receipt):
    suffix = "iphonesimulator" if platform.endswith("simulator") else "iphoneos"
    if product.parent.resolve() != (derived / "Build/Products").resolve() or not product.name.endswith("-" + suffix):
        raise ValueError(f"Wrong products directory for {platform}")
    file = f"{platform}/libgodotkit.a"
    archive = digest(product / "libgodotkit.a")
    if archive != receipt["files"][file] or archive != digest(ROOT / FRAMEWORK / file):
        raise ValueError(f"Wrong or stale native archive for {platform}")
    for module in ["SwiftGodot", "SwiftGodotRuntime", "SwiftGodotKit"]:
        if not (product / (module + ".o")).stat().st_size:
            raise ValueError(f"Missing compiled {module} object")


def check(derived, log, lock, product, platform):
    expected = pins(SWIFT / "Package.resolved")
    if pins(lock) != expected or pins(ROOT / "Package.resolved") != expected:
        raise ValueError("Binding, Kit and application locks must agree")
    verify_log(log.read_text(errors="replace"))
    packages = derived / "SourcePackages"
    state = json.loads((packages / "workspace-state.json").read_text())["object"]
    verify_dependencies(expected, packages, state)
    verify_product(derived, product, platform, build_receipt())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("derived-data", "log", "lock", "product-dir"):
        parser.add_argument("--" + flag, required=True, type=Path)
    parser.add_argument("--slice", choices=SLICES, required=True)
    args = parser.parse_args()
    try:
        check(args.derived_data, args.log, args.lock, args.product_dir, args.slice)
    except (KeyError, ValueError, OSError, TypeError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(f"Verified local bindings, package revisions and {args.slice} engine.")

"""Check the graph used by an Xcode build, including incremental builds."""
import argparse
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.stage_runtime import FRAMEWORK, ROOT, SLICES, build_receipt, digest

SWIFT = ROOT.parent / "SwiftGodot"


def source_pins(lock):
    """Read a SwiftPM source graph, including independent developer tools."""
    result = {}
    for pin in json.loads(lock.read_text())["pins"]:
        key = pin["identity"]
        if key in result or pin["kind"] != "remoteSourceControl":
            raise ValueError(f"Duplicate or invalid dependency {key}")
        result[key] = (pin["location"], pin["state"])
    return result


def pins(lock):
    result = source_pins(lock)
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
        changes = subprocess.check_output(
            ["git", "-C", directory, "--no-optional-locks", "status", "--porcelain", "--untracked-files=normal"],
            text=True)
        if changes:
            raise ValueError(f"Modified dependency checkout for {name}")
    artifacts = state["artifacts"]
    if len(artifacts) != 1 or Path(artifacts[0]["path"]).resolve() != ROOT / FRAMEWORK:
        raise ValueError("Expected only the staged local engine")
    if artifacts[0]["source"]["type"] != "local" or artifacts[0]["targetName"] != "ios_libgodot":
        raise ValueError("Unexpected engine provider")


def verify_sources(log):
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


def verify_log(log):
    verify_sources(log)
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


def load_commands(binary):
    return subprocess.check_output(["otool", "-l", binary], text=True)


def verify_runtime(derived, product, app):
    """Verify the linker inputs and the SwiftGodot image the app can actually load."""
    if app.parent != product or product.parent != derived / "Build/Products":
        raise ValueError("Expected a bundle in the current build products")
    intermediate = derived / "Build/Intermediates.noindex"

    def objects(project, target, name):
        folder = intermediate / project / product.name
        lists = list(folder.glob(f"{target}/Objects-normal/arm64/{name}.LinkFileList"))
        if len(lists) != 1:
            raise ValueError(f"Expected one {name} link input list, found {len(lists)}")
        # Xcode may record /tmp even when the build root is /private/tmp.
        # Resolve the directory while preserving the required object names.
        return {p.parent.resolve() / p.name for p in map(Path, shlex.split(lists[0].read_text()))}

    host = objects(app.stem + ".build", "*.build", app.stem)
    framework = objects("SwiftGodot.build", "SwiftGodot-product-t.build", "SwiftGodot")
    objects_dir = product.resolve()
    required = {objects_dir / "SwiftGodot.o", objects_dir / "SwiftGodotRuntime.o"}
    if objects_dir / "SwiftGodotKit.o" not in host or not required <= framework:
        raise ValueError("Missing SwiftGodotKit or source-built bindings in the linker inputs")

    relative = "SwiftGodot.framework/SwiftGodot"
    source = product / "PackageFrameworks" / relative
    debug = app / (app.stem + ".debug.dylib")
    commands = load_commands(debug if debug.is_file() else app / app.stem)
    if f"name @rpath/{relative} (offset " not in commands:
        raise ValueError("Missing SwiftGodot framework import")
    # The simulator can use DerivedData. A device needs its own embedded copy.
    for path in re.findall(r"(?m)^ +path (.+) \(offset ", commands):
        # Xcode's Debug link can put the Mac's package output before the
        # bundle. That exact absolute path is unavailable on the iPhone.
        absolute_package = (product.is_absolute() and Path(path).is_absolute()
                            and Path(path).resolve() == objects_dir / "PackageFrameworks")
        if product.name == "Debug-iphoneos" and absolute_package:
            continue
        candidate = Path(path.replace("@loader_path", str(app)).replace("@executable_path", str(app))) / relative
        if not candidate.is_file():
            continue
        if (absolute_package or candidate == source) and product.name.endswith("-iphonesimulator"):
            return
        if candidate == app / "Frameworks" / relative:
            # Xcode may strip the embedded copy. Its Mach-O UUID must survive.
            uuids = re.findall(r"(?m)^ +uuid (.+)$", load_commands(source))
            if len(uuids) == 1 and re.findall(r"(?m)^ +uuid (.+)$", load_commands(candidate)) == uuids:
                return
        raise ValueError(f"SwiftGodot resolves to an unexpected framework at {candidate}")
    raise ValueError("SwiftGodot framework cannot be resolved by the app")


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
    parser.add_argument("--app", type=Path)
    parser.add_argument("--slice", choices=SLICES, required=True)
    args = parser.parse_args()
    try:
        check(args.derived_data, args.log, args.lock, args.product_dir, args.slice)
        apps = [args.app] if args.app else [p for p in args.product_dir.glob("*.app") if not p.name.endswith("-Runner.app")]
        if len(apps) != 1:
            raise ValueError("Expected a single application to verify. Specify --app to select one.")
        verify_runtime(args.derived_data, args.product_dir, apps[0])
    except (KeyError, ValueError, OSError, TypeError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(f"Verified local bindings, package revisions and {args.slice} engine.")

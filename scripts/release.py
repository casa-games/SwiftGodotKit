"""Verify exact sibling commits and check a coordinated source release. Never publish."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts import engine_source
from scripts.maintenance import verify_locks
from scripts.upstream import PROJECTS, STACK, engine_pin, git, head, revision

KIT = STACK / "SwiftGodotKit"
PROOF = KIT / "build" / "clean-stack.json"
LANES = {
    "engine": ("GodotApple", "build", "test", "verify", "test-abi", "test-gles"),
    "bindings": ("SwiftGodot", "verify", "build-docs"),
    "host": ("SwiftGodotKit", "stage", "doctor", "verify-bridge", "test"),
    "package": ("SwiftGodotKit", "verify-package"),
    "signal": ("SwiftGodotKit", "verify-signal"),
    "demo": ("SwiftGodotKit", "verify-demo"),
}
PHASES = (("engine", "bindings"), ("host",), ("package", "signal", "demo"))


def snapshot(root):
    result = {}
    for name in PROJECTS:
        repo = root / name
        result[name] = head(repo)
        if git(repo, "status", "--porcelain", "--untracked-files=normal"):
            raise ValueError(f"Commit or set aside edits in {name} before verifying")
    return result


def url(name):
    return f"https://github.com/casa-games/{name}.git"


def checkout(source, destination, commits, live):
    for name, sha in commits.items():
        target = destination / name
        if live:
            args = ["--branch", "main", "--depth=1", url(name)]
        else:
            args = ["--no-hardlinks", str(source / name)]
        subprocess.run(["git", "clone", "--quiet", "--no-checkout", *args, target], check=True)
        if live and head(target) != sha:
            raise ValueError(f"Public main differs for {name}. Check upstream-status LIVE=1.")
        git(target, "checkout", "--quiet", "--detach", revision(sha))
    if snapshot(destination) != commits:
        raise ValueError("The fresh checkouts do not match the requested revisions")


def lane(root, name, env):
    project, *targets = LANES[name]
    log = root / (name + ".log")
    start = time.monotonic()
    with log.open("x") as stream:
        for target in targets:
            print(f"{project} · {target} · {log}", flush=True)
            result = subprocess.run(["make", target], cwd=root / project, env=env,
                                    stdout=stream, stderr=subprocess.STDOUT)
            if result.returncode:
                raise ValueError(f"{project} {target} failed. Inspect {log}")
    seconds = round(time.monotonic() - start, 2)
    print(f"{project} passed in {seconds}s", flush=True)
    return seconds


def build_environment(root):
    env = os.environ.copy()
    for key in ("MAKEFLAGS", "MFLAGS", "MAKEOVERRIDES", "SWIFTGODOT_SCRATCH", "SIMULATOR_ID",
                "GENERATE_DOCS", "DOCS_OUTPUT", "GAME_ROOT", "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(key, None)
    env["KIT_BUILD_ROOT"] = str(root / "xcode")
    return env


def prepare_engine(root, env, live):
    pin = engine_source.read_pin(root)
    if live:
        engine_source.fetch(pin, root / "godot")
        env["GODOT_SOURCE"] = str(root / "godot")
    else:
        # Local rehearsals may test an unpublished runtime. Resolve before changing cwd.
        env["GODOT_SOURCE"] = str(Path(env.get("GODOT_SOURCE") or STACK / "godot").resolve())
    return pin


def prepare_editor(source, root, env):
    """Reuse the verified external tool without bringing old iOS products into a clean build."""
    command = [sys.executable, "-IB", "scripts/editor.py", "verify"]
    host = source / "GodotApple"
    clean = root / "GodotApple"
    editor = subprocess.check_output(command, cwd=host, env=env, text=True).strip()
    env["GODOT_BIN"] = editor
    pin = json.loads((clean / "config/godot.json").read_text())
    receipt = Path("build/editors") / revision(pin["revision"]) / "editor.json"
    (clean / receipt).parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(host / receipt, clean / receipt)
    subprocess.run(command, cwd=clean, env=env, check=True)


def run_phases(root, env):
    # Independent Xcode schemes have separate output roots and disposable simulators.
    # Never launch a host build before the staged runtime and bridge checks pass.
    workers = int(env.get("STACK_WORKERS", "3"))
    if not 1 <= workers <= 3:
        raise ValueError("Use STACK_WORKERS=1, 2 or 3")
    times = {}
    with ThreadPoolExecutor(max_workers=workers) as pool:
        for phase in PHASES:
            tasks = {name: pool.submit(lane, root, name, env) for name in phase}
            for name, task in tasks.items():
                times[name] = task.result()
    return times


def verify_clean(live):
    start = time.monotonic()
    commits = snapshot(STACK)
    root = Path(tempfile.mkdtemp(prefix="casa-stack-")).resolve()
    print(f"Fresh stack and logs · {root}", flush=True)
    checkout(STACK, root, commits, live)
    env = build_environment(root)
    pin = prepare_engine(root, env, live)
    prepare_editor(STACK, root, env)
    times = run_phases(root, env)
    if snapshot(root) != commits or snapshot(STACK) != commits:
        raise ValueError("Checkout changed during verification")
    proof = dict(version=2, godot=pin, public=live, repositories=commits, seconds=times,
                 totalSeconds=round(time.monotonic() - start, 2),
                 verifiedAt=datetime.now(timezone.utc).isoformat())
    output = PROOF if live else PROOF.with_name("local-stack.json")
    output.parent.mkdir(exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=output.parent, delete=False) as tmp:
        json.dump(proof, tmp, indent=2)
        tmp.write("\n")
    Path(tmp.name).replace(output)
    print(f"Verified in {proof['totalSeconds']}s · {output}")


def check_proof(proof, commits, pin):
    if not isinstance(proof, dict):
        raise ValueError("Expected a public build record")
    times = proof.get("seconds")
    finished = datetime.fromisoformat(str(proof.get("verifiedAt")))
    if (not isinstance(times, dict) or set(times) != set(LANES)
            or finished.tzinfo is None
            or any(type(v) not in (int, float) or not math.isfinite(v) or v <= 0
                   for v in (*times.values(), proof.get("totalSeconds")))
            or proof["totalSeconds"] < max(times.values())
            or proof.get("version") != 2 or proof.get("godot") != pin or proof.get("public") is not True
            or proof.get("repositories") != commits):
        raise ValueError("No matching public proof. Run make verify-clean LIVE=1.")


def check_remote(repo, sha, tag):
    refs = ["refs/heads/main"]
    if tag:
        if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
            raise ValueError("Use a release tag such as v0.4.0")
        refs += ["refs/tags/" + tag, "refs/tags/" + tag + "^{}"]
    raw = git(repo, "ls-remote", url(repo.name), *refs)
    actual = {name: oid for oid, name in (row.split("\t") for row in raw.splitlines())}
    if actual.get(refs[0]) != sha:
        raise ValueError(f"{repo.name} public main differs from the verified checkout")
    if tag and (refs[1] not in actual or actual.get(refs[2]) != sha):
        raise ValueError(f"{repo.name} needs an annotated {tag} pointing to {sha}")


def check_consumer(root, game, commits):
    commit = head(game)
    path = Path("tools/godot/engine.lock.json")
    for item in [game / path, *(game / "apple").glob("*.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")]:
        relative = item.relative_to(game)
        if git(game, "show", f"{commit}:{relative}") != item.read_text().removesuffix("\n"):
            raise ValueError(f"Commit {relative} before checking release pins")
    verify_locks(game)
    lock = json.loads((game / path).read_text())
    engine = json.loads((root / "GodotApple/config/godot.json").read_text())
    if lock["repositories"] != commits or lock.get("godot") != engine_pin(engine):
        raise ValueError(f"{game.name} pins do not match the stack")


def release_check(tag, game):
    commits = snapshot(STACK)
    if not PROOF.is_file():
        raise ValueError("Missing proof. Run make verify-clean LIVE=1.")
    proof = json.loads(PROOF.read_text())
    pin = engine_source.read_pin(STACK)
    check_proof(proof, commits, pin)
    if game:
        check_consumer(STACK, game, commits)
    else:
        verify_locks()
    with tempfile.TemporaryDirectory() as scratch:
        engine_source.fetch(pin, Path(scratch) / "godot", commits_only=True)
    print(f"Godot {pin['revision']} · upstream {pin['upstream_revision']} · published")
    for name, sha in commits.items():
        check_remote(STACK / name, sha, tag)
        print(f"{name} · {sha} · public main" + (f" · {tag}" if tag else ""))
    print(f"Matched public clean build from {proof['verifiedAt']}. No refs changed.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("source")
    sub.add_parser("clean").add_argument("--live", action="store_true")
    check = sub.add_parser("check")
    check.add_argument("--tag")
    check.add_argument("--game", type=Path)
    args = parser.parse_args()
    if args.action == "source":
        engine_source.bootstrap(STACK)
    elif args.action == "clean":
        verify_clean(args.live)
    else:
        release_check(args.tag, args.game)


if __name__ == "__main__":
    try:
        main()
    except (KeyError, ValueError, TypeError, OSError, subprocess.SubprocessError) as exc:
        sys.exit(f"Stack verification stopped. {exc}")

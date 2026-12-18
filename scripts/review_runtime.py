"""Run the coordinated local runtime review and retain a receipt per invocation."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts import upstream

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT.parent / "GodotApple"
SG = ROOT.parent / "SwiftGodot"


def revisions():
    result = {}
    for repo in (ENGINE, SG, ROOT):
        if upstream.git(repo, "status", "--porcelain"):
            raise ValueError(f"Commit intended changes before reviewing {repo.name}")
        result[repo.name] = upstream.head(repo)
    return result


def run(folder, env, name, cwd, *command):
    print(name, flush=True)
    with (folder / (name + ".log")).open("w") as log:
        subprocess.run(command, cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)


def review(folder):
    env = os.environ.copy()
    env.pop("SWIFTGODOT_TEST_FILTER", None)
    initial = revisions()
    report = dict(revisions=initial, passed=False, steps=[])
    def step(name, cwd, *command):
        started = time.monotonic()
        result = dict(name=name, passed=False)
        report["steps"].append(result)
        try:
            run(folder, env, name, cwd, *command)
            result["passed"] = True
        finally:
            result["seconds"] = round(time.monotonic() - started, 3)
    try:
        step("staging", ROOT, "make", "test")
        step("verify-engine", ENGINE, "make", "verify")
        step("host", ROOT, "scripts/stage-runtime.sh", "--check")
        step("gles", ENGINE, "make", "test-gles")
        step("bindings", SG, "make", "verify-modern")
        step("review-fixtures", SG, sys.executable, "-IB", "-m", "unittest", "discover",
             "-s", "scripts/review")
        strict = subprocess.check_output(["make", "--no-print-directory", "-s", "strict-path"],
                                         cwd=ENGINE, env=env, text=True).strip()
        scratch = Path(env.get("SWIFTGODOT_SCRATCH", SG / ".build")).resolve()
        for lane, editor in (("official", env["GODOT_BIN"]), ("strict", strict)):
            env["GODOT_BIN"] = editor
            step(lane + "-bridge", ROOT, "scripts/test-bridge")
            step(lane + "-isolation", SG, "scripts/test-runtime-diagnostics",
                 "--bin-path", scratch / "debug", "--output-dir", folder / lane,
                 "RegistrationIdentityTests", "MethodRegistrationTests", "MemoryLeakTests",
                 "BuiltinMathParityTests", "GodotMainActorTests")
        if revisions() != initial:
            raise ValueError("Source revisions changed during the review")
        report["passed"] = True
    finally:
        (folder / "review.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    output = ROOT / "build/runtime-reviews"
    output.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(dir=output))
    print(f"Runtime review logs in {folder}", flush=True)
    try:
        review(folder)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Runtime review failed. {error}")

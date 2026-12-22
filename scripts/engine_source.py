"""Recover a pinned Godot pair from published Git objects, independent of developer refs."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

from scripts.upstream import engine_pin, revision

UPSTREAM = "https://github.com/godotengine/godot.git"
CASA = "https://github.com/casa-games/godot.git"


def read_pin(root):
    native = json.loads((root / "GodotApple/config/godot.json").read_text())
    bindings = json.loads((root / "SwiftGodot/Dependencies/godot.json").read_text())
    current = revision(native["revision"])
    base = revision(native["upstream_revision"])
    owner = "godotengine/godot" if base == current else "casa-games/godot"
    if native["repository"] != owner:
        raise ValueError(f"Expected the runtime to come from {owner}")
    editor = f"{native['version'].replace('-', '.')}.custom_build.{current[:9]}"
    if (bindings["revision"], bindings["version"]) != (current, editor):
        raise ValueError(f"SwiftGodot must be generated from {editor} at {current}")
    return engine_pin(native)


def git(directory, *args):
    env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    env["GIT_TERMINAL_PROMPT"] = "0"
    result = subprocess.run(["git", "--no-lazy-fetch", *args], cwd=directory,
                            env=env, capture_output=True, text=True)
    if result.returncode:
        raise ValueError(f"Godot {args[0]} failed. {result.stderr.strip()}")
    return result.stdout.strip()


def fetch(pin, destination, *, commits_only=False):
    """Use an empty object database for each public check, including the release gate."""
    base, current = pin["upstream_revision"], pin["revision"]

    def get(remote, sha, name):
        # The final release check only needs commit identities and the actual parent.
        options = ["--filter=tree:0"] if commits_only else []
        git(destination, "fetch", "-q", "--no-tags", "--depth=1", "--no-recurse-submodules",
            *options, remote, f"{sha}:refs/heads/{name}")
        if git(destination, "rev-parse", f"refs/heads/{name}^{{commit}}") != sha:
            raise ValueError(f"Fetched {name} differs from {sha}")

    destination.mkdir()
    git(destination, "init", "-q", "-b", "bootstrap")
    if base != current:
        refs = git(destination, "ls-remote", CASA, "refs/heads/casa/runtime", "refs/tags/casa/archive/*")
        published = {oid for oid, name in (item.split() for item in refs.splitlines())
                     if name == "refs/heads/casa/runtime" or name.endswith("^{}")}
        if current not in published:
            raise ValueError(f"Publish {current} on casa/runtime or an annotated casa/archive/* tag")
    get(UPSTREAM, base, "upstream-base")
    if base != current:
        get(CASA, current, "runtime")
        # A depth-one fetch hides parents from revision walks. Inspect the commit itself.
        headers = git(destination, "cat-file", "commit", current).split("\n\n", 1)[0].splitlines()
        if [line for line in headers if line.startswith("parent ")] != [f"parent {base}"]:
            raise ValueError(f"Expected runtime {current} to be a single commit on {base}")


def bootstrap(root):
    """Set up archive inputs for a standalone checkout without modifying an existing clone."""
    target = root / "godot"
    if target.exists() or target.is_symlink():
        raise ValueError(f"{target} already exists. Use a fresh directory or keep your existing checkout.")
    pin = read_pin(root)
    with tempfile.TemporaryDirectory(dir=root) as scratch:
        source = Path(scratch) / "godot"
        fetch(pin, source)
        git(source, "checkout", "-q", "--detach", pin["revision"])
        source.rename(target)
    print(f"Godot {pin['revision']} · {target}")

"""Inspect committed stack history. Never fetch objects or update tracking refs."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import subprocess
import sys

STACK = Path(__file__).resolve().parents[2]
PROJECTS = ("GodotApple", "SwiftGodot", "SwiftGodotKit")
OWNERS = {"origin": "casa-games", "upstream": "migueldeicaza", "cafecito": "cafecito-games"}


def git(repo, *args, optional=False, data=None):
    result = subprocess.run(["git", "--no-optional-locks", "--no-lazy-fetch", *args],
                            cwd=repo, capture_output=True, text=True, timeout=45, input=data)
    if result.returncode:
        if optional and result.returncode == 1:
            return None
        raise ValueError(f"{repo.name} git {args[0]} failed. {result.stderr.strip()}")
    return result.stdout.removesuffix("\n")


def head(repo):
    if Path(git(repo, "rev-parse", "--show-toplevel")).resolve() != repo.resolve():
        raise ValueError(f"Expected a Git checkout at {repo}")
    return git(repo, "rev-parse", "--verify", "HEAD")


def revision(value):
    if not isinstance(value, str) or not re.fullmatch("[0-9a-f]{40}", value):
        raise ValueError("Expected a full Git revision")
    return value


def public_tip(repo, project, branch="main"):
    ref = f"refs/heads/{branch}"
    result = git(repo, "ls-remote", "--refs", f"https://github.com/{project}.git", ref)
    sha, _, name = result.partition("\t")
    if name != ref:
        raise ValueError(f"Missing {project} {branch}")
    return revision(sha)


def cached_tip(repo, remote, project):
    # A fork cloned from a different account can have a misleading origin/main.
    url = git(repo, "config", "--get", f"remote.{remote}.url", optional=True)
    paths = ("https://github.com/", "git@github.com:", "ssh://git@github.com/")
    if not url or url.rstrip("/").removesuffix(".git").lower() not in {
            prefix + project.lower() for prefix in paths}:
        return None
    return git(repo, "rev-parse", "--verify", "--quiet", f"refs/remotes/{remote}/main^{{commit}}",
               optional=True)


def available(repo, sha):
    return git(repo, "rev-parse", "--verify", "--quiet", revision(sha) + "^{commit}", optional=True)


def compare(repo, local, tip, detailed):
    if not tip:
        return dict(status="no trusted tracking ref")
    if tip == local:
        return dict(status="same commit", ahead=0, behind=0)
    if not available(repo, tip):
        return dict(status="fetch tip to compare")
    if git(repo, "rev-parse", "--is-shallow-repository") == "true":
        return dict(status="shallow history")
    if not git(repo, "merge-base", local, tip, optional=True):
        return dict(status="no common ancestor")
    ahead, behind = map(int, git(repo, "rev-list", "--left-right", "--count", f"{local}...{tip}").split())
    result = dict(status="diverged" if ahead and behind else "ahead" if ahead else "behind",
                  ahead=ahead, behind=behind)
    if detailed:
        # Same patch ID can survive a cherry-pick, but also a later revert.
        # Keep that clue distinct from ancestry and from the net tree delta.
        commits = git(repo, "log", "--no-color", "--no-show-signature", "--right-only", "--cherry-mark", "--no-merges",
                      "--format=%m %H %s", f"{tip}...{local}")
        result["localNonMerges"] = [
            dict(commit=line[2:42], subject=line[43:], equivalentPatch=line.startswith("="))
            for line in commits.splitlines()
        ]
        result["treeDiff"] = git(repo, "diff", "--no-ext-diff", "--shortstat", tip, local).strip()
    return result


def inspect(repo, live, detailed):
    local = head(repo)
    refs = {}
    for remote, owner in OWNERS.items():
        if repo.name == "GodotApple" and remote != "origin":
            continue
        project = f"{owner}/{repo.name}"
        tip = public_tip(repo, project) if live else cached_tip(repo, remote, project)
        refs[remote] = dict(project=project, tip=tip, **compare(repo, local, tip, detailed))
    return dict(head=local, dirty=bool(git(repo, "status", "--porcelain")), refs=refs)


def patch_status(source, patch):
    def applies(*options):
        return git(source, "apply", "--cached", "--check", *options, "-", data=patch,
                   optional=True) is not None
    forward, reverse = applies(), applies("--reverse")
    if reverse and not forward:
        return "reverse applies, review for removal"
    if forward and not reverse:
        return "forward applies"
    return "ambiguous" if forward else "context or prerequisite differs"


def engine_pin(config):
    return {key: config[key] for key in ("version", "revision", "upstream_revision")}


def engine_info(repo, local, live, source):
    # The engine comes from a release archive, not a Git ancestor of GodotApple.
    lock = json.loads(git(repo, "show", local + ":config/godot.json"))
    info = dict(version=lock["version"], revision=revision(lock["revision"]),
                upstream_revision=revision(lock["upstream_revision"]), patches={})
    if live:
        info["master"] = public_tip(repo, "godotengine/godot", "master")
    if source:
        info["testedAgainst"] = head(source)
        if git(source, "diff", "--cached", "--quiet", info["testedAgainst"], optional=True) is None:
            raise ValueError("Godot source index differs from HEAD. Use a clean index.")
    for name in git(repo, "ls-tree", "-r", "--name-only", local, "--", "patches").splitlines():
        if name.endswith(".patch"):
            info["patches"][name] = (patch_status(source, git(repo, "show", f"{local}:{name}") + "\n")
                                     if source else "supply --godot-source to check")
    return info


def consumer(stack, game, repos, engine):
    lock = json.loads((game / "tools/godot/engine.lock.json").read_text())
    pins = {}
    for name, repo in repos.items():
        pin = revision(lock["repositories"][name])
        origin = repo["refs"]["origin"]["tip"]
        path = stack / name
        status = "missing commit"
        if pin == repo["head"]:
            status = "current HEAD"
        elif available(path, pin):
            matches = git(path, "diff", "--quiet", pin, repo["head"], optional=True) is not None
            status = "different revision, identical tree" if matches else "different tree"
        pins[name] = dict(revision=pin, status=status, casaMain=(pin == origin if origin else None))
    return dict(name=game.name, pins=pins, engineMatches=lock.get("godot") == engine_pin(engine))


def collect(stack, live=False, detailed=False, games=(), source=None):
    with ThreadPoolExecutor(max_workers=3) as pool:
        rows = pool.map(lambda name: inspect(stack / name, live, detailed), PROJECTS)
        repos = dict(zip(PROJECTS, rows, strict=True))
    engine = engine_info(stack / "GodotApple", repos["GodotApple"]["head"], live, source)
    return dict(mode="live main tips" if live else "cached tracking refs", repositories=repos,
                engine=engine, consumers=[consumer(stack, game, repos, engine) for game in games])


def show(report):
    print(f"Committed revisions · {report['mode']}")
    for name, repo in report["repositories"].items():
        print(f"{name}  {repo['head'][:10]}" + (" · local edits excluded" if repo["dirty"] else ""))
        for ref in repo["refs"].values():
            label = f"  {ref['project']}/main  {(ref['tip'] or '—')[:10]}"
            if "ahead" in ref:
                print(f"{label}  HEAD +{ref['ahead']} / -{ref['behind']} commits")
            else:
                print(label, ref["status"])
            if "treeDiff" in ref:
                print("    " + (ref["treeDiff"] or "identical trees"))
                for change in ref["localNonMerges"]:
                    marker = "≈" if change["equivalentPatch"] else "+"
                    print(f"    {marker} {change['commit'][:10]} {change['subject']}")
    if any("localNonMerges" in ref for repo in report["repositories"].values() for ref in repo["refs"].values()):
        print("Counts include merges. Listed changes exclude merges. ≈ means patch match only, review for reverts.")
    engine = report["engine"]
    print(f"Godot {engine['version']}  {engine['revision'][:10]} · upstream base {engine['upstream_revision'][:10]}")
    if "master" in engine:
        print("  godotengine/godot master", engine["master"][:10])
    if "testedAgainst" in engine:
        print("  Independent checks against", engine["testedAgainst"][:10])
    for name, status in engine["patches"].items():
        print(" ", name, "·", status)
    for game in report["consumers"]:
        print(game["name"], "· engine", "matches" if game["engineMatches"] else "differs")
        for name, pin in game["pins"].items():
            casa = {True: "at main", False: "differs from main", None: "main unknown"}[pin["casaMain"]]
            print(f"  {name}  {pin['revision'][:10]}  {pin['status']} · {casa}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("status", "diff"))
    parser.add_argument("--live", action="store_true", help="Query public tips without fetching objects")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--game", type=Path, action="append", default=[], help="Read a consumer engine lock")
    parser.add_argument("--godot-source", type=Path, help="Check patches against a local Godot Git checkout")
    args = parser.parse_args()
    report = collect(STACK, args.live, args.command == "diff", args.game, args.godot_source)
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        show(report)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
        sys.exit(f"Upstream inspection failed. {error}")

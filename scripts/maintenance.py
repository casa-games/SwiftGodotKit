"""Compare release channels with the actual Apple stack. Never mutate active pins."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from xml.etree import ElementTree

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.check_graph import ROOT, SWIFT, pins
from scripts import consumer_tools, upstream
from scripts.stage_runtime import GODOT as ENGINE, NATIVE

OUTPUT = Path(subprocess.check_output([ROOT / "scripts/build-root"], text=True).strip()) / "updates"
APPLE = json.loads((NATIVE / "config/apple.json").read_text())
DOCS = SWIFT / "Dependencies/DocC.resolved"
SIGNAL = ROOT / "Examples/AppleHost"
DEMO = ROOT / "Samples/AxolotlDemo"
APPLE_FEED = "https://developer.apple.com/news/releases/rss/releases.rss"
SWIFT_FEED = "https://www.swift.org/api/v1/install/releases.json"
NODE_FEED = "https://nodejs.org/dist/index.json"
WORKFLOW = SWIFT / ".github/workflows/swift.yml"


def run(*args, cwd=None):
    return subprocess.check_output(args, text=True, cwd=cwd, timeout=90).strip()


def numbers(version):
    if not re.fullmatch(r"\d+(?:\.\d+){0,2}", version):
        raise ValueError(f"Expected a stable release, got {version}")
    parts = tuple(map(int, version.split(".")))
    return parts + (0,) * (3 - len(parts))


def latest_tag(raw):
    values = re.findall(r"refs/tags/v?(\d+\.\d+\.\d+)$", raw, re.M)
    if not values:
        raise ValueError("No stable release tags")
    return max(values, key=numbers)


def inventory(game=None):
    if ENGINE["version"].endswith("-dev"):
        yield "Godot master", ENGINE["upstream_revision"], "master:godotengine/godot"
    else:
        yield "Godot", ENGINE["version"].removesuffix("-stable"), "github:godotengine/godot-builds"
    docs = pins(DOCS)
    for name, (url, state) in docs.items():
        yield name, state["version"], "tags:" + url
    spec = (SIGNAL / "project.yml").read_text()
    yield "XcodeGen", re.search(r"minimumXcodeGenVersion: ([\d.]+)", spec)[1], "github:yonaskolb/XcodeGen"
    for line in WORKFLOW.read_text().splitlines():
        if re.match(r"^\s*(?:- )?uses:", line):
            action = re.fullmatch(r"\s*(?:- )?uses: ([\w.-]+/[\w.-]+)@[a-f0-9]{40} # v([\d.]+)", line)
            if not action:
                raise ValueError(f"Expected a pinned GitHub action: {line}")
            sha = line.split("@", 1)[1].split()[0]
            yield action[1], action[2], f"action:{action[1]}@{action[2]}#{sha}"
    yield "Python", APPLE["python"], "tags:https://github.com/python/cpython.git"
    yield "uv", APPLE["uv"], "pypi:uv"
    for path in [NATIVE / "requirements.txt"] + ([game / "tools/requirements.txt"] if game else []):
        for line in path.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith(("#", "--hash=")):
                continue
            pin = re.fullmatch(r"([a-zA-Z0-9_.-]+)==([\d.]+)", line.removesuffix("\\").strip())
            if not pin:
                raise ValueError("Expected an exact Python requirement in requirements.txt")
            yield pin[1], pin[2], "pypi:" + pin[1]
    if game:
        yield from consumer_tools.inventory(game, docs)
    for name, key in (("Xcode", "xcode"), ("macOS", "macos"), ("iOS", "ios")):
        yield name, APPLE[key], "apple:" + name
    yield "Swift (upstream)", APPLE["swift"], "swift:releases"


def download(url):
    request = Request(url, headers={"User-Agent": "SwiftGodotKit-release-review"})
    with urlopen(request, timeout=20) as stream:
        return stream.read()


def apple_versions(data):
    titles = [item.text for item in ElementTree.fromstring(data).findall(".//item/title")]
    result = {}
    for title in titles:
        found = re.fullmatch(r"(iOS|macOS|Xcode) (\d+(?:\.\d+){0,2}) \([^)]+\)", title or "")
        if found:
            name, version = found.groups()
            result[name] = max(version, result.get(name, "0"), key=numbers)
    return result


def github_release(source):
    endpoint = f"repos/{source}/releases/latest"
    try:
        return json.loads(download("https://api.github.com/" + endpoint))
    except HTTPError as error:
        # Repeated checks can exhaust the anonymous GitHub quota. Ask the
        # installed CLI for the same public record without handling tokens.
        error.close()
        if (error.code not in (403, 429) or (error.headers or {}).get("X-RateLimit-Remaining") != "0"
                or not shutil.which("gh")):
            raise
        return json.loads(run("gh", "api", "--hostname", "github.com", endpoint))


def lookup(channel):
    kind, source = channel.split(":", 1)
    if kind == "master":
        return upstream.public_tip(NATIVE, source, "master")
    if kind == "tags":
        return latest_tag(run("git", "ls-remote", "--tags", "--refs", source,
                              "refs/tags/[0-9]*", "refs/tags/v[0-9]*"))
    if kind == "action":
        repo, reference = source.split("@")
        version, revision = reference.split("#")
        tag = "refs/tags/v" + version
        raw = run("git", "ls-remote", "--tags", f"https://github.com/{repo}", tag, tag + "^{}")
        refs = {ref: sha for sha, ref in (line.split() for line in raw.splitlines())}
        if refs.get(tag + "^{}", refs.get(tag)) != revision:
            raise ValueError(f"Pinned action revision differs from {repo} v{version}")
        return lookup("github:" + repo)
    if kind == "github":
        release = github_release(source)
        if release["draft"] or release["prerelease"]:
            raise ValueError("Unstable release")
        tag = release["tag_name"].removeprefix("v").removesuffix("-stable")
        return tag.removeprefix("jq-") if source == "jqlang/jq" else tag
    if kind == "npm":
        return json.loads(download(f"https://registry.npmjs.org/{source}/latest"))["version"]
    if channel == "node:lts":
        versions = [item["version"][1:] for item in json.loads(download(NODE_FEED))
                    if item["lts"] and re.fullmatch(r"v\d+\.\d+\.\d+", item["version"])]
        if not versions:
            raise ValueError("No Node.js LTS release in distribution feed")
        return max(versions, key=numbers)
    if kind == "brew":
        return json.loads(download(f"https://formulae.brew.sh/api/formula/{source}.json"))["versions"]["stable"]
    if kind == "pypi":
        return json.loads(download(f"https://pypi.org/pypi/{source}/json"))["info"]["version"]
    if kind == "swift":
        data = json.loads(download(SWIFT_FEED))
        return max((v["name"] for v in data if re.fullmatch(r"\d+\.\d+(?:\.\d+)?", v["name"])), key=numbers)
    raise ValueError(f"Unknown channel {channel}")


def compare(name, current, newest):
    if name == "Godot master":
        return "current" if upstream.revision(current) == upstream.revision(newest) else "review master"
    if name in ("CMake", "WebP", "Node.js (LTS)") and current == "missing":
        numbers(newest)
        return "optional tool missing"

    def version(value):
        # ImageMagick's numeric suffix is a stable patch level.
        if name == "ImageMagick":
            match = re.fullmatch(r"(\d+\.\d+\.\d+)-(\d+)", value)
            if not match:
                raise ValueError("Expected a stable ImageMagick release with a patch number")
            return (*numbers(match[1]), int(match[2]))
        return numbers(value)

    old, new = version(current), version(newest)
    if old == new:
        return "current"
    if old > new:
        return "check feed"
    if name == "iOS" and old[:2] == new[:2]:
        return "OS patch, keep SDK"
    if name == "macOS" and old[:2] == new[:2]:
        return "OS patch, keep host minimum"
    if name == "Swift (upstream)":
        return "review Xcode compiler"
    return "upgrade"


def review(rows):
    try:
        apple = apple_versions(download(APPLE_FEED))
    except (OSError, ElementTree.ParseError) as exc:
        print(f"Apple feed unavailable: {exc}", file=sys.stderr)
        apple = {}

    def fetch(row):
        name, current, channel = row
        record = dict(name=name, current=current, channel=channel)
        try:
            value = apple[name] if channel.startswith("apple:") else lookup(channel)
            record.update(latest=value, status=compare(name, current, value))
        except (OSError, KeyError, ValueError, subprocess.SubprocessError) as exc:
            record.update(status="unverified", error=str(exc))
        return record

    with ThreadPoolExecutor(max_workers=5) as pool:
        return list(pool.map(fetch, rows))


def verify_locks(game=None):
    expected = pins(SWIFT / "Package.resolved")
    locks = [workspace / "Package.resolved" for workspace in (ROOT, SIGNAL, DEMO)]
    app_locks = []
    if game:
        app_locks = list((game / "apple").glob("*.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"))
        if not app_locks:
            raise ValueError("Missing app package lock under apple/")
        locks.extend(app_locks)
    for lock in locks:
        if pins(lock) != expected:
            raise ValueError("Dependency drift in consumer Xcode lock" if lock in app_locks
                             else f"Dependency drift in {lock}")
    if not expected.items() <= pins(DOCS).items():
        raise ValueError("Documentation graph has conflicting binding versions")


def verify_configuration():
    verify_locks()
    engine_sdk = APPLE["ios"]
    for root in (ROOT, SWIFT, SWIFT / "Tests/RuntimeLifecycle", NATIVE):
        with tempfile.TemporaryDirectory() as scratch:
            manifest = json.loads(run("swift", "package", "--scratch-path", scratch, "dump-package", cwd=root))
        platforms = {p["platformName"]: p["version"] for p in manifest["platforms"]}
        if manifest["toolsVersion"]["_version"] != APPLE["swift"]:
            raise ValueError(f"{root.name} Swift tools version differs from the selected compiler")
        if root.name != "RuntimeLifecycle" and platforms.get("ios") != engine_sdk:
            raise ValueError(f"{root.name} has a different iOS deployment target")
        if root in (SWIFT, SWIFT / "Tests/RuntimeLifecycle") and platforms.get("macos") != APPLE["macos"]:
            raise ValueError(f"{root.name} has a different macOS deployment target")
    version = run("xcodegen", "--version").split()[-1]
    for spec in (SIGNAL, DEMO):
        config = (spec / "project.yml").read_text()
        if f"minimumXcodeGenVersion: {version}" not in config or f'xcodeVersion: "{APPLE["xcode"]}"' not in config:
            raise ValueError(f"{spec.name} has different Xcode or XcodeGen requirements")
    print("Swift tools, platform requirements and application and documentation locks agree.")


def modernized_manifest(text, available):
    def bump(match):
        name = match[2].rsplit("/", 1)[-1].removesuffix(".git").lower()
        version = max(match[3], available[name], key=numbers)
        return match[1] + version + '"'
    return re.sub(r'(\.package\(url: "([^"]+)", from: ")([\d.]+)"', bump, text)


def verify_candidates(dest, versions):
    docs = pins(dest / "DocC.resolved")
    if not pins(dest / "Package.resolved").items() <= docs.items():
        raise ValueError("Candidate graphs conflict")
    for name, (_, state) in docs.items():
        if name not in versions:
            raise ValueError(f"New dependency {name} needs an upstream review")
        if numbers(state["version"]) != numbers(versions[name]):
            raise ValueError(f"{name} resolved to {state['version']} instead of {versions[name]}. Check constraints.")


def swift_candidates(rows):
    """Only the binding package and its documentation graph are editable."""
    sources = {name: "tags:" + url for name, (url, _) in pins(DOCS).items()}
    return {r["name"]: r["latest"] for r in rows if sources.get(r["name"]) == r["channel"]}


def prepare(rows, dest):
    versions = swift_candidates(rows)
    manifest = modernized_manifest((SWIFT / "Package.swift").read_text(), versions)
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        folder = Path(tmp)
        for name in ("Generator", "Sources", "Plugins", "Tests"):
            shutil.copytree(SWIFT / name, folder / name,
                            ignore=shutil.ignore_patterns(".build", "bin", ".godot", ".swiftpm"))
        (folder / "Package.swift").write_text(manifest)
        for mode, file in [("0", "Package.resolved"), ("1", "DocC.resolved")]:
            subprocess.run(["swift", "package", "update"], cwd=folder,
                           env=dict(os.environ, GENERATE_DOCS=mode), check=True)
            shutil.copyfile(folder / "Package.resolved", dest / file)
    (dest / "Package.swift").write_text(manifest)
    verify_candidates(dest, versions)
    print(f"Review proposed Swift files and all tool versions under {dest}. Active locks unchanged.")


def show(report):
    if "godot" in report:
        engine = report["godot"]
        print(f"Godot {engine['version']} at {engine['revision']}")
    print(f"{'Component':26} {'Selected':12} {'Upstream':12} Decision")
    for row in report["components"]:
        print(f"{row['name']:26} {row['current'][:12]:12} {row.get('latest','—')[:12]:12} {row.get('status','offline')}")
        if row.get("error"):
            print("  " + row["error"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["doctor", "inventory", "outdated", "update", "report"])
    parser.add_argument("--game", type=Path, help="Include an optional local consumer's dev tools")
    args = parser.parse_args()
    if args.command == "doctor":
        verify_configuration()
        return
    if args.command == "report":
        report = json.loads((OUTPUT / "latest.json").read_text())
        print(report["checkedAt"])
        show(report)
        return
    verify_locks(args.game)
    rows = list(inventory(args.game))
    if args.command == "inventory":
        show({"godot": ENGINE, "components": [dict(name=n, current=v) for n, v, _ in rows]})
        return
    OUTPUT.mkdir(parents=True, exist_ok=True)
    commits = {path.name: run("git", "rev-parse", "HEAD", cwd=path) for path in (NATIVE, SWIFT, ROOT)}
    if args.game:
        commits["consumer"] = run("git", "rev-parse", "HEAD", cwd=args.game)
    report = dict(checkedAt=datetime.now(timezone.utc).isoformat(), commits=commits, godot=ENGINE, components=review(rows))
    show(report)
    dest = Path(tempfile.mkdtemp(prefix="review-", dir=OUTPUT))
    (dest / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    shutil.copyfile(dest / "report.json", dest / "latest.json")
    (dest / "latest.json").replace(OUTPUT / "latest.json")
    if any(row["status"] in ("unverified", "check feed") for row in report["components"]):
        raise ValueError("Incomplete release data. Review the report before preparing updates.")
    if args.command == "update":
        prepare(report["components"], dest)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, subprocess.SubprocessError) as exc:
        sys.exit(f"Dependency check failed: {exc}")

"""Discover optional consumer dependencies without importing its code."""
import re
import shutil
import subprocess

from scripts.check_graph import source_pins


def swift_tools(apple, shared):
    lock = apple / "Package.resolved"
    if not lock.is_file():
        if (apple / "Package.swift").is_file():
            raise ValueError("Missing consumer Swift tools lock")
        return
    for name, (url, state) in source_pins(lock).items():
        if shared.get(name) == (url, state):
            continue
        # Only approved public sources may enter network requests and reports.
        if (not re.fullmatch(r"https://github\.com/(?:apple|swiftlang)/[\w.-]+", url)
                or name != url.rsplit("/", 1)[1].removesuffix(".git").lower()
                or not re.fullmatch(r"\d+\.\d+\.\d+", state.get("version", ""))):
            raise ValueError("Review consumer Swift package source and release before discovery")
        # The tools graph can select another release of a shared dependency.
        label = f"{name} (tools)" if name in shared else name
        yield label, state["version"], "tags:" + url


def selected(text, variable, tool):
    values = re.findall(rf"^{variable}\s*=\s*(.*)$", text, re.M)
    match = re.fullmatch(r"""(["']?)(\d+\.\d+\.\d+(?:-\d+)?)\1""", values[0].strip()) if len(values) == 1 else None
    if not match:
        raise ValueError(f"Expected one exact version for {tool}")
    return match[2]


def releases(tools):
    # Discover the constant from the download tag itself. Never import Python
    # or source shell scripts just to obtain the selected releases.
    sources = {"ImageMagick/ImageMagick": "ImageMagick", "jqlang/jq": "jq", "sfztools/sfizz": "sfizz"}
    for file in sorted(tools.rglob("*.py")):
        if "tests" in file.relative_to(tools).parts:
            continue
        text = file.read_text()
        for repo, name in sources.items():
            prefix = f"https://github.com/{repo}/releases/download/"
            if prefix not in text:
                continue
            tag = text.split(prefix, 1)[1].split("/", 1)[0].removeprefix(name + "-")
            match = re.fullmatch(r"\{(\w+)\}", tag)
            if not match:
                raise ValueError(f"Review {name} release tag")
            yield name, selected(text, match[1], name), "github:" + repo
    for script in sorted(tools.glob("*.sh")):
        text = script.read_text()
        if "playwright@" in text:
            pin = re.search(r"playwright@\$(\w+)", text)
            if not pin:
                raise ValueError("Review Playwright npm pin")
            yield "Playwright", selected(text, pin[1], "Playwright"), "npm:playwright"


def installed(tool, flag, *, directory="/opt/homebrew/bin", prefix=""):
    exe = shutil.which(tool, path=directory) or shutil.which(tool)
    if not exe:
        return "missing"
    output = subprocess.check_output([exe, flag], text=True, timeout=10)
    # cwebp also prints the version of libsharpyuv on a separate line.
    match = re.match(re.escape(prefix) + r"(\d+\.\d+\.\d+)(?:\r?\n|$)", output)
    if not match:
        raise ValueError(f"Expected a stable version from {tool}")
    return match[1]


def brew_tools(game):
    brewfile = game / "Brewfile"
    if not brewfile.is_file():
        return
    packages = set(re.findall(r"""^brew\s+["']([^"']+)["']""", brewfile.read_text(), re.M))
    if "cmake" in packages:
        yield "CMake", installed("cmake", "--version", prefix="cmake version "), "brew:cmake"
    if "webp" in packages:
        yield "WebP", installed("cwebp", "-version"), "brew:webp"
    majors = {pkg.removeprefix("node@") for pkg in packages if re.fullmatch(r"node@\d+", pkg)}
    if "node" in packages or majors:
        # A consumer can prepend a versioned keg even when the Brewfile
        # uses the generic formula. Do not accidentally inspect a global alpha.
        for script in (game / "tools").glob("*.sh"):
            majors.update(re.findall(r"""^(?:export )?PATH=["']?/opt/homebrew/opt/node@(\d+)/bin:""",
                                     script.read_text(), re.M))
        if len(majors) > 1:
            raise ValueError("Conflicting Node.js majors in Brewfile and tool scripts")
        major = next(iter(majors), None)
        keg = f"node@{major}" if major else "node"
        current = installed("node", "-v", directory=f"/opt/homebrew/opt/{keg}/bin", prefix="v")
        if major and current != "missing" and current.split(".")[0] != major:
            raise ValueError(f"Expected Node.js {major} for consumer tools")
        yield "Node.js (LTS)", current, "node:lts"


def inventory(game, shared):
    yield from swift_tools(game / "apple", shared)
    seen = set()
    for name, version, channel in releases(game / "tools"):
        if name in seen:
            raise ValueError(f"Duplicate consumer installer for {name}")
        seen.add(name)
        yield name, version, channel
    yield from brew_tools(game)

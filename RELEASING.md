# Coordinated source releases

The stack uses three exact Git revisions. GodotApple supplies the native
runtime. SwiftGodot supplies the bindings. SwiftGodotKit joins them in a
Swift host. A single release tag identifies a compatible combination.
A repository can receive the next tag without any source changes.

## Review the changes

Run the commands from this checkout with its two siblings alongside it.
Use [the supported tools and editor](COMPATIBILITY.md). For a new
checkout follow [the standalone setup](README.md#start-here). For local
rehearsals of a pending engine change, provide a sibling `godot` checkout
or set `GODOT_SOURCE` to the absolute path of your source repository.

| Command | Question |
| --- | --- |
| `make upstream-status` | Which commits are checked out, dirty, ahead or behind? |
| `make upstream-diff LIVE=1` | What do we carry relative to Casa Games, Miguel de Icaza and Cafecito? |
| `make upstream-diff GODOT_SOURCE=/path/to/godot` | Which engine patches apply or reverse independently against that Git index? |
| `make upstream-status GAME_ROOT=/path/to/app JSON=1` | Which sibling and engine revisions does a consumer pin in `tools/godot/engine.lock.json`? |

Offline reports read local remote-tracking refs. `LIVE=1` reads canonical
public branch tips without fetching objects or changing checkouts. Use full
clones and fetch the desired remotes when a comparison lacks history.
A shallow checkout suffices for a build. A missing comparison never means
zero differences. To include several consumers, run
`python3.15 -IB scripts/upstream.py status --game ../app-one --game ../app-two`.
Keep consumer paths and local reports private.

Git ancestry, equivalent patches and identical file trees answer different
questions. A patch can have been reverted. A reverse-applicable hunk can
be unrelated to the fix. Inspect the implementation and rerun its regression
test before removing any local change. GodotApple starts with an archive,
so compare its patches directly against Godot. Treat each Swift upstream
as an independent port.

## Verify and publish

1. Run `make verify-stack` locally. This builds and stages both engine slices
   and runs engine, ABI, GLES, Swift, documentation, bridge, simulator, sample
   and unsigned iPhone checks. Use `make verify-clean` for an additional
   isolated rehearsal of committed changes before publication.
2. Review and merge each changed repository in dependency order. Compare
   the tested head and the resulting merge with
   `git diff --exit-code <tested-head> <merge> --`. Review unexpected differences.
   Check out the public merge commits and confirm the three working trees
   are clean. Leave unmodified siblings at their reviewed main revisions.
3. Run `make verify-clean LIVE=1`. Each public main must match the current
   checkout. The command clones all three public sources into a temporary
   directory. It ignores local `GODOT_SOURCE` overrides and fetches the
   locked engine and upstream base from GitHub. A patched runtime must be
   a single child of the upstream base and appear on `casa/runtime` or a
   published annotated `casa/archive/*` tag. Publish and verify the old
   archive tag before moving the runtime branch. When the two revisions
   match, only the official Godot commit is needed.

   The build runs the engine and bindings concurrently, then runs
   staging, bridge and unit checks. The package, Signal and demo builds
   then use separate Xcode output directories in parallel. Set `JOBS` per
   worker and `STACK_WORKERS=1` for serial execution on smaller hosts. The
   clean checkout rechecks the external editor against its own inputs and
   the copied editor receipt. Installed SDKs and download caches may be
   reused. Both iOS slices and all Xcode products start fresh.
4. Inspect the printed log directory and `build/clean-stack.json`. It records
   the three package commits, engine and upstream revisions, elapsed times
   and completion date. Build records before version 2 lack the engine pins
   and must be regenerated for this gate. The local
   rehearsal writes `build/local-stack.json` separately. Failed runs print
   the log path and do not replace the last successful record. The logs and
   working directories remain local for diagnosis. Remove the printed
   temporary directory when finished reviewing it.
5. Check consumer builds independently. Run `make release-check` with
   `GAME_ROOT=/path/to/app` for a consumer using the same engine lock format.
   Even without a consumer, this compares the public build record with
   the current checkouts, public main tips, binding generator, Swift package
   locks and both published engine commits. With `GAME_ROOT`, it checks the
   committed consumer locks too. It does not sign or publish.
6. On approval, publish an annotated tag such as `v0.4.0` at each verified
   revision. Run `make release-check RELEASE_TAG=v0.4.0` to check all three
   public tags and their targets. Each ref update is independent. If one
   fails, check the existing targets and complete only the missing tags.
   Never move an existing release tag to repair a partial release.

This is a check of a release in progress. Once main advances, the current
release check will require a new proof. To reproduce an older release,
check out its three published tags and use `make verify-clean`.

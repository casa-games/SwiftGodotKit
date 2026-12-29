# Godot 4.9 development builds on iOS

This branch supports one embedded engine in an arm64 iPhone app on iOS 27.3.
GodotApple pins the editor and both native slices to the same source.
Both Swift packages compile in Swift 6 language mode.

Use the consumer’s `tools/godot/engine.lock.json` to select the three
package commits. In the matching GodotApple checkout, `config/godot.json`
records the full runtime `revision` and the `upstream_revision` it builds on.
Run `make upstream-status GAME_ROOT=/path/to/app` to compare those pins.
The 4.9-dev editor reports `4.9.dev.custom_build.` followed by the first
nine characters of the runtime revision. Staging also checks the full
revision against SwiftGodot’s generator inputs, even on a cache hit.

Keep Godot’s `master` free of Casa patches. The `casa/runtime` branch carries
the GLES correction that initializes unavailable GPU timestamps to zero.
The annotated `casa/archive/*` tags preserve earlier engine revisions.
Use the locked commits for builds and rollback. The branch tip can move
while a consumer still uses a previous revision.

| Owner | Reviewed inputs | How to check them |
| --- | --- | --- |
| GodotApple | macOS 27.3 minimum, Xcode 27.3, Apple Swift 6.4.4, macOS and iOS SDKs 27.3, Python 3.15.3, uv 0.14.0 and SCons 4.11.1 | `make doctor` in GodotApple validates the local toolchain. `make verify-artifact` checks each member of both static archives. |
| SwiftGodot | SwiftSyntax 604.0.0 and ArgumentParser 1.8.2. DocC also resolves DocC Plugin 1.5.0 and SymbolKit 1.0.0. | Check `Package.resolved` and `Dependencies/DocC.resolved` independently. Run `make verify` and `make build-docs` there. |
| SwiftGodotKit | XcodeGen 2.49.1, iOS 27.3, a sibling SwiftGodot checkout and the staged engine | Run `make doctor` and `make verify-host` here. The samples compare their package graphs, checkout revisions, compiled binding objects and engine archive with the reviewed inputs. |

The Swift forks retain the original histories of
[SwiftGodot](https://github.com/migueldeicaza/SwiftGodot/commit/3a4b608044504c86edf1e9d54441cbcd0f883d49)
and [SwiftGodotKit](https://github.com/migueldeicaza/SwiftGodotKit/commit/b361ea0bc752dfe3dc596c8c6d906750631aba4f).
The bindings adapt selected ideas from
[Cafecito Games](https://github.com/cafecito-games/SwiftGodot/commit/c12e61bd58b7f15bd462ad7966ddd7a3e85de788).
GodotApple maintains a small set of patches and builds from a checksum-pinned engine archive.

The macOS minimum applies to the build host and both SwiftGodot package
manifests. The iOS deployment target and SDK pins are independent. A macOS
patch upgrade requires a local engine rebuild to refresh its receipt. The
SwiftGodot Actions workflow is manual. Run the full suite locally before
publishing a release.

## Refresh the stack

Run from the root of SwiftGodotKit. The commands share the same release
inventory. Supply `GAME_ROOT=/absolute/path/to/consumer` for a local consumer.
The consumer stays outside the public package graph. Its revision appears as
`consumer` in the local report. Its checkout name and path stay out of the
component table.

The app's Xcode lock must still match the bindings exactly. An independent
`apple/Package.resolved` adds Swift tool dependencies, including transitive
ones, to the review. Identical pins appear once. A different selection in
the tools graph gets a separate row. Discovery accepts versioned public
packages from the Apple and Swift GitHub organizations. Review a new source
before admitting it to the inventory.

The consumer review reads exact Python pins from `tools/requirements.txt`.
It reads ImageMagick, jq and sfizz versions from the constants in Python
release URLs under `tools/` and the Playwright version from the shell
installer's npm argument. These scripts are never executed. For CMake, WebP
and Node.js entries in the Brewfile, the check reads the installed CLI versions,
preferring Apple Silicon Homebrew. The WebP version comes from `cwebp`.
Node.js follows the versioned keg selected by the Brewfile or a script's
leading PATH entry. The comparison uses the newest stable LTS release in
the [Node distribution index](https://nodejs.org/dist/index.json).
Missing optional tools are reported separately. Review
installer changes alongside these checks. A new download source needs a
matching discovery rule and test.

1. Run `make inventory` offline. Before each change, run `make outdated` to
   compare the recorded upstream engine parent with Godot master and
   the other selected versions with stable releases. A changed master tip
   calls for a source review. The command leaves pins untouched. Include build tools,
   documentation dependencies and pinned GitHub actions. Missing or older
   upstream data blocks preparation. When the anonymous GitHub quota is
   exhausted, an installed `gh` CLI can fetch the same public release through
   its existing login. Retry a failed feed before updating.
2. Run `make update` to repeat discovery, try new direct SwiftPM constraints
   across major version boundaries in a temporary copy and resolve both
   package graphs. Only SwiftGodot's package and documentation sources feed
   the proposed manifest. Consumer tool updates stay in the report for
   their owner to apply. Review the proposed manifest, locks and report. Active
   files, installed software and system settings stay unchanged. `make report`
   displays the last release check. The JSON also captures local Git revisions.
3. Review changes in the owning repository. Update tool pins and hashes by
   hand. Keep the editor, engine archive, headers and API export together.
   A Swift.org toolchain release can precede Apple's compiler. An iOS patch can
   precede an SDK. Check Xcode and the actual deployment targets independently.
   Run `make -C ../GodotApple editor` and `make runtime` after a change.
   Regenerate SwiftGodot’s API and header from that editor when changing
   the source revision. Verify the exports with `make doctor`.
4. Adopt the reviewed Swift manifest and locks in SwiftGodot. Resolve each
   consumer against those exact package revisions and retain each resolver's
   own origin hash. Regenerate both sample projects and any consuming app.
   Commit the input changes in dependency order. Keep a record of the previous
   revisions and engine digest to reproduce the last working combination.
5. Run `make verify-stack` and follow the [clean release checks](RELEASING.md). Verify the consuming
   app independently with a fresh resource export, simulator journeys and an
   unsigned Release link. Record the tested Git revisions in the consumer.
   If a group fails, hold that group at the last passing versions while
   independently verified changes proceed.

## What the checks establish

The package and Signal exercise the simulator's Compatibility renderer.
`make probe-metal` compiles selected iPhone engine files with OpenGL disabled
and runs an independent Metal buffer write on a disposable simulator. A
successful readback tests the simulator's Metal API. The simulator slice selects
OpenGL ES there. Metal presentation, audio interruptions, real touch and
backgrounding on iPhone need separate hardware testing.

Frame waits verify exact frame boundaries. Ordinary asynchronous signals can
resume on a later frame, especially under worker load. Immediate callbacks
require an engine-thread emitter. The host supports a single engine lifetime.
Extension reloads reuse it. Destroying and recreating the engine in one
process remains unverified. The shared-runtime shutdown fixture deliberately
keeps a cached default resource until process exit.

## Modern API verification

Run `make -C ../GodotApple strict-editor` once after changing the native
toolchain or source. Run `make verify-modern` here for the coordinated
comparison. SwiftGodot checks the pinned interface and runs its compiled
extensions on both the standard editor and the verified `deprecated=no`
editor. The iOS tests and unsigned Release builds use the normal embedded
archives. The strict editor is a macOS test tool only.

### Bridge lifecycle

Run `make verify-bridge` after building the sibling SwiftGodot host library.
The fixture keeps one engine and one extension loaded for 100 registrations
of the manually registered bridge. A process-wide Swift initializer used to
drop both the method and signal on registration two. Like generated classes,
the bridge now uses SwiftGodot's per-registration guard. Reading the initializer
twice must leave exactly one copy of each member.

GDScript creates three instances via ClassDB during the first registration.
Godot treats later registrations at the editor level as editor-only, so the
remaining rounds use the same Swift constructor as the app. All 300 instances
must deliver a Swift signal to GDScript, return exactly one reply to Swift with
the original view ID, then release their native ID. The test also checks both
registries on removal, duplicate scene cleanup and the separate core marker.

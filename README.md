# SwiftGodotKit for iOS

This Casa Games fork embeds a Godot 4.9 development build in a SwiftUI app. The app owns
startup and the display lifecycle. The Kit runs the embedded engine on the
main actor, forwards touch and window events, and lets Swift exchange messages
with a running scene. It uses [Miguel de Icaza's SwiftGodotKit](https://github.com/migueldeicaza/SwiftGodotKit)
at [b361ea0](https://github.com/migueldeicaza/SwiftGodotKit/commit/b361ea0bc752dfe3dc596c8c6d906750631aba4f)
as its starting point. The [upstream MIT license](LICENSE) applies.

See the [tested versions and remaining checks](COMPATIBILITY.md) before
changing the engine, the bindings or the host.

## Start here

The 27.3 stack uses three sibling checkouts. GodotApple builds the
engine, SwiftGodot generates the Swift bindings, and SwiftGodotKit connects
both to SwiftUI. Only the Kit and the bindings are Swift package dependencies
of the example app.

Use an Apple silicon Mac with macOS 27.3 or newer, Xcode 27.3 (Swift 6.4.4), the
iOS 27.3 Simulator runtime, XcodeGen 2.49.1, Python 3.15.3 and uv 0.14.0.
Both arm64 slices target iOS 27.3. See [compatibility](COMPATIBILITY.md)
for the engine pins, toolchain and dependency list.

To try the standalone samples from release `v0.4.0`, start in an empty
directory. All three packages share a tag. The native Godot commit is
recorded separately in `GodotApple/config/godot.json`.

```sh
set -e
for package in GodotApple SwiftGodot SwiftGodotKit; do
    git clone --depth 1 --branch v0.4.0 "https://github.com/casa-games/${package}.git"
done
cd SwiftGodotKit
make engine-source
make -C ../GodotApple restore-uv
make -C ../GodotApple editor
make runtime
make doctor
make verify-host
```

For an existing app, select each package commit from its engine lock.
`make engine-source` creates a shallow sibling `../godot` from the exact
published Git commits and leaves existing directories alone. It checks the
generator identity and parent before checking out the runtime. GodotApple
uses that repository to recreate its two checksum-pinned archives. If you
already have both commits and their trees, you can instead point
`GODOT_SOURCE` at that checkout with an absolute path. Keep the verified
engine and matching bindings together when switching releases.

GodotApple owns the editor and XCFramework caches. All games using this
stack can share the same three sibling checkouts. Leave `GODOT_BIN` unset
to select the pinned editor automatically. An explicit absolute path must
match the verified executable's digest and reported version.

Run `make runtime` again after changing native inputs or switching revisions.
It asks GodotApple to validate, restore or build the matching framework.
The Kit checks both slices, headers and receipt digests. It also compares
the full source revision and editor version in SwiftGodot’s
`Dependencies/godot.json` with GodotApple’s engine pin. A matching staged
framework keeps its files and modification times, so opening a second game
does not invalidate Xcode inputs. A replacement uses an independent
copy-on-write clone on APFS, with ordinary copying on other volumes.
`make stage` rechecks an existing artifact in depth without compiling it.
Git ignores the staged bytes. Keep the engine notices with any redistribution.

## Verify the integration

Use `make test` for offline checks of staging, dependency verification and
release comparison. `make verify-host` also runs the package tests and
[Signal](Examples/AppleHost) on disposable simulators, compiles both for
unsigned iPhone Release and builds [Axolotl](Samples/AxolotlDemo) for the
simulator. Only use `SIMULATOR_ID` to supply an existing test simulator you
want to reuse. Each application must resolve the same local SwiftGodot and
SwiftGodotKit and the same reviewed remote revisions.

Run `make verify` to include the engine, ABI, bindings and DocC checks.
`make verify-stack` builds and stages the engine, then runs the integrated
checks. `make verify-clean` rebuilds all three committed repositories from
isolated clones. Use `make verify-clean LIVE=1` for the public release proof.
See [Coordinated releases](RELEASING.md) for status, comparison and tag checks.
Set `JOBS` to limit parallel builds. Logs go under `scripts/build-root`'s
printed path, outside Xcode's watched package directories. Use an absolute
`KIT_BUILD_ROOT` to override it. Run the iOS checks sequentially.

Use `make inventory`, `make outdated`, `make update` and `make report`
for [dependency reviews](COMPATIBILITY.md#refresh-the-stack).

## Embed the engine

Add both Swift packages locally. Link SwiftGodotKit and embed the dynamic
SwiftGodot framework in the app. For XcodeGen set `embed: true` on the
SwiftGodot product, as in [Signal](Examples/AppleHost/project.yml).
A simulator can load the framework from DerivedData even when the device
bundle is incomplete. Export `main.pck` with the same verified editor and include it in the
app resources.

```swift
import SwiftUI
import SwiftGodotKit

@MainActor
struct GameScreen: View {
    @State private var game = GodotApp(packFile: "main.pck")

    var body: some View {
        GodotAppView(onReady: { handle in
            guard handle.isReady() else { return }
            // Connect to the scene here.
        })
        .environment(\.godotApp, game)
    }
}
```

Keep a single engine and preserve its primary view while it is running.
iPhone uses Metal with Mobile rendering. The Apple silicon simulator uses
OpenGL ES with Compatibility rendering. SwiftUI supplies display scale and
the attached window supplies bounds. Programmatic secondary windows, engine
restart in the same process and deployment to other Apple platforms need
separate integration testing.

## Measure startup and frame cost

Set `game.onStartupTiming` and `game.onFrameTiming` before starting the
engine. Both default to `nil` and run synchronously on the main actor.
Store samples in a bounded buffer and process them after the run. A slow
callback delays the next tick. Calling `stop()` clears both callbacks.

- Startup reports source validation and argument preparation, native instance
  creation, initial surface binding and engine startup. A failed attempt can
  end after any phase. Use the startup failure event for the reason.
- Each iOS frame sample covers the rendering layer's start, Godot iteration,
  the layer's stop and the host bridge poll. The first sample marks the first
  executed tick. A paused or skipped tick emits nothing.
- Times are in Core Animation seconds. `timestamp` and `targetTimestamp`
  come directly from the display link. `startTime` and `endTime` delimit
  host work. Durations ending in `MS` are milliseconds. Thread CPU time
  excludes time blocked and work on other threads. A gap between elapsed and
  CPU time can have multiple causes. On the simulator the OpenGL ES present
  call occurs inside `endRenderingMS`. Metal can wait inside `iterationMS`.
  These timings cannot confirm GPU completion or display presentation.

To compare simulator rendering costs, set `game.simulatorRenderScale` before
creating the primary view under `#if targetEnvironment(simulator)`.
The default is 1. A value of 0.5 halves each drawable dimension while keeping
the same view bounds and mapping touches to the scaled window. Values outside
0.25 through 1 fall back to the original scale. The simulator still reports
the physical screen's scale separately. Temporary empty or subpixel
layouts preserve the last usable surface until a valid size arrives.

## Swift 6 migration notes

- `GodotApp`, `GodotAppViewHandle`, callbacks and native surface handling
  run on `MainActor`. This matches this host's UIKit frame driver. Other
  hosts can run Godot on a different thread.
- Replace `runOnGodotThread(async:…)` with `runOnGodotThread { … }`. Calls
  on the main actor execute synchronously when the engine has started.
  Use `await` from other actors and carry only transferable values across.
- Register event handlers before launch to receive structured startup
  failures. Runtime events are `Sendable`. Raw scene nodes and messages
  stay on the engine actor. Treat source paths in diagnostics as private.
- Only `GodotApp` mutates its instance. The embedded C entry points are
  resolved at startup. Cached method handles expire at shutdown. The
  extension callbacks and UIKit lifecycle handlers check main-actor isolation
  at their synchronous boundaries.

## Host and view lifetime

Use `GodotApp.start()` and `GodotApp.stop()` to own the embedded engine. The raw
instance, creation and destruction functions are now module-internal. Starting
an active app returns its existing start status and resumes a paused instance.
A recursive start during startup or teardown returns false.

Use pause and resume for temporary interruptions. Removing a view invalidates
its handle. An invalid handle cannot send messages or change another view's
drawing state. Keep engine-backed values inside the engine lifetime.

An explicit stop cancels pending delivery, disconnects view callbacks, releases
touches, invalidates display links and clears event subscriptions. Calling stop
from a host callback defers destruction until the outermost engine operation
returns. Register fresh handlers if retrying after a failed startup and stop.
Removing and recreating a native engine inside the same process still needs
dedicated integration testing.

## Runtime regression review

From clean, committed sibling trees with the host already staged and both
the standard and strict editors prepared, run `make review-runtime`. This checks the framework and
the staged copy, runs the paired GLES Simulator probe and binding suites,
and then exercises class identity, method lifetime, bridge round trips,
signals, memory and math on both editors. The harness records input commits,
individual logs, durations and pass/fail in a new `build/runtime-reviews`
directory each time. The probes and their JSON summaries live
beside the receipt under `probes` and `probes/strict`. A changed revision
invalidates the review. Pass `GAME_ROOT=/absolute/path/to/game` to also verify
the consumer's package and native lock before and after all checks. Leave it
unset to review a candidate before updating an app lock. Set
`SWIFTGODOT_SCRATCH` to an absolute path for a separate binding build.
The app's release checks, physical phone runs and upstream PRs remain separate.

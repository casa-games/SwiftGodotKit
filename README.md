# SwiftGodotKit for iOS

This Casa Games fork embeds a Godot 4.8 game in a SwiftUI app. The app owns
startup and the display lifecycle. The Kit runs the embedded engine on the
main actor, forwards touch and window events, and lets Swift exchange messages
with a running scene. It uses [Miguel de Icaza's SwiftGodotKit](https://github.com/migueldeicaza/SwiftGodotKit)
at [b361ea0](https://github.com/migueldeicaza/SwiftGodotKit/commit/b361ea0bc752dfe3dc596c8c6d906750631aba4f)
as its starting point. The [upstream MIT license](LICENSE) applies.

See the [tested versions and remaining checks](COMPATIBILITY.md) before
changing the engine, the bindings or the host.

## Start here

This source preview uses three sibling checkouts. GodotApple builds the
engine, SwiftGodot generates the Swift bindings, and SwiftGodotKit connects
both to SwiftUI. Only the Kit and the bindings are Swift package dependencies
of the example app.

Use an Apple silicon Mac with macOS 27.2.1, Xcode 27.2 (Swift 6.4.2), the
iOS 27.2 Simulator runtime, XcodeGen 2.49.1, Python 3.15.3 and uv 0.13.15.
Install the [official Godot 4.8 stable editor](https://github.com/godotengine/godot-builds/releases/tag/4.8-stable).
Both arm64 slices target iOS 27.2. See [compatibility](COMPATIBILITY.md)
for the complete tool and dependency list.

Run these commands in a new directory. The explicit revisions select the
reviewed source even if a fork opens on an upstream branch. Detached HEAD
is expected. Create a branch before making your own changes.

```sh
git clone --no-checkout https://github.com/casa-games/GodotApple.git
git -C GodotApple switch --detach a7b725c9a5b86faae7d037273374f12b30a7052c
git clone --no-checkout https://github.com/casa-games/SwiftGodot.git
git -C SwiftGodot switch --detach 588851a99fcc46c5b31be9cd34852bc95783ec10
git clone --no-checkout https://github.com/casa-games/SwiftGodotKit.git
git -C SwiftGodotKit switch --detach f4df32ed65e392d9d037627cc1aedcc7ca18569f
```

Set `GODOT_BIN` to the executable inside the editor app. Build and stage the
engine before opening the package in Xcode. The first build downloads the
pinned Godot source and build tools.

```sh
cd SwiftGodotKit
export GODOT_BIN=/Applications/Godot.app/Contents/MacOS/Godot
make doctor
make -C ../GodotApple build
make stage
make verify-host
```

Stage again after rebuilding the engine. The staging check compares the
receipt, headers, toolchain and each file digest before replacing the local
framework. Both the receipt and the framework must come from a trusted build.
Git ignores the staged files. Retain the engine notices with any redistribution.

## Verify the integration

Use `make test` for offline checks of staging, dependency verification and
release comparison. `make verify-host` also runs the package tests and
[Signal](Examples/AppleHost) on disposable simulators, compiles both for
unsigned iPhone Release and builds [Axolotl](Samples/AxolotlDemo) for the
simulator. Only use `SIMULATOR_ID` to supply an existing test simulator you
want to reuse. Each application must resolve the same local SwiftGodot and
SwiftGodotKit and the same reviewed remote revisions.

Run `make verify` to include the engine, ABI, bindings and DocC checks.
`make verify-clean` uses fresh SwiftGodot test and Xcode product directories.
It retains the staged engine and existing download and documentation caches.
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
bundle is incomplete. Include a Godot 4.8 pack named `main.pck` in the app
resources.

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

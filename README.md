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

Use an Apple silicon Mac with Xcode 27.2, Swift 6.4.2, Python 3 and an iOS
Simulator runtime. This branch builds arm64 iOS and iOS Simulator. The package
declares iOS 17 as its minimum, with verification on iOS 27.2. The upstream
desktop files, TrivialSample and 4.7 payload scripts remain for comparison.
The iOS checkout uses [AppleHost](Examples/AppleHost) and the workflow below.

Keep all three checkouts side by side for Swift 6 development. The precompiled
baseline only requires GodotApple and SwiftGodotKit. Set
`SWIFTGODOT_FROM_SOURCE=0` before resolving the package in that mode.

```text
GodotApple/        builds the embedded engine and its receipt
SwiftGodot/        supplies the Swift bindings in source mode
SwiftGodotKit/     hosts the engine in SwiftUI
```

From the root of SwiftGodotKit, build the runtime first. Stage it before
opening this package in Xcode. Re-stage after a runtime update.

```sh
make -C ../GodotApple build
make -C ../GodotApple verify
./scripts/stage-runtime.sh
python3 -EBs -m unittest discover -s Tests/Staging -v
./scripts/check-ios.sh
```

Staging checks the 4.8 stable revision and every file digest against
`libgodot.json` alongside the framework. This verifies consistency with the
local build receipt. Both files should come from a trusted build. A failed
check leaves the existing framework intact. The framework is ignored by Git.
Keep the engine's notices with any redistributed build.

## Choose one Swift bindings provider

| Selection | Swift package | Use |
| --- | --- | --- |
| `SWIFTGODOT_FROM_SOURCE=0` | [SwiftGodotBinary 0.99.2](https://github.com/migueldeicaza/SwiftGodotBinary/tree/v0.99.2) | Compatibility baseline for the iOS host |
| Default, or `SWIFTGODOT_FROM_SOURCE=1` | Local `../SwiftGodot` | Test the 4.8 source fork, its generator and its Swift 6 migration |

```sh
SWIFTGODOT_FROM_SOURCE=0 ./scripts/check-ios.sh
```

Each run creates a disposable simulator for the package tests, removes it,
and builds an unsigned iPhone Release product. Set `DEVICE_TYPE` to a compatible
simulator device type identifier if iPhone 17e is unavailable. Review the
Xcode build logs in `build/check-binary` or `build/check-source`. The script
skips App Intents metadata extraction for this package, which has no intents.

Use the same provider for your app and the Kit. Mixing two copies of the Swift
bindings can register conflicting types in one engine. The Kit itself always
compiles in Swift 6 mode. Binary mode uses an existing prebuilt dependency and
cannot verify the language mode of the SwiftGodot sources. Check a new binding
against the selected engine API before introducing a new call. The staging
check covers the engine files, while [AppleHost](Examples/AppleHost) exercises
a real scene and input handling. A physical device is required to validate Metal.

## Embed the engine

Add SwiftGodotKit as a local package dependency, link its library, and include
a Godot 4.8 pack named `main.pck` in your app's resources.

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

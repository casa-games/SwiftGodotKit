# Signal

A small SwiftUI host for an interactive Godot 4.8 scene on iPhone. Tap the planet to change its color. The count lives entirely in [the scene](Scene/signal.gd). [SwiftUI](App/SignalApp.swift) shows the value received from Godot and sends a method call to reset it. Even the initial zero is a round trip through the engine.

## Verify locally

Use an Apple silicon Mac, Xcode 27.2, Swift 6.4.2, XcodeGen 2.49.1 and the official Godot 4.8 stable editor. This sample targets an iOS 27.2 iPhone. Place GodotApple and SwiftGodotKit beside one another. For the source build, add the SwiftGodot fork beside them. From this directory run the following commands.

```sh
make -C ../../../GodotApple build
../../scripts/stage-runtime.sh
export GODOT_BIN=/Applications/Godot.app/Contents/MacOS/Godot
xcrun simctl list devices available
export SIMULATOR_ID="<UDID of a test iPhone>"
./verify.sh binary
```

The binary baseline uses SwiftGodotBinary 0.99.2. Run `./verify.sh source` to exercise the local SwiftGodot checkout. Each mode generates a project for its own binding provider. Run the modes sequentially. Xcode must use the same `SWIFTGODOT_FROM_SOURCE` setting as the generated project. The script sets this for command-line builds.

The script exports the scene in a clean directory, builds an unsigned Release app, then runs XCTest on the simulator. It fails on build warnings. It also checks the linked engine revision, bundled pack and dependency lock. The resource pack stays in `.build`. Logs and derived data go to `SwiftGodotKit/build/AppleHost-<mode>`. For a cold build, use an empty build directory. Re-run the script after scene changes. The generated project and pack stay out of Git.

## What the tests prove

- A missing pack surfaces a startup failure.
- The first label proves that the scene was found, the native call ran and the signal reached SwiftUI.
- A tap increments the counter. The test waits for iOS to background the app and for Godot to report a drawn frame after regaining focus. Only then does it tap again and expect exactly two. The native reset returns it to zero.
- Inspect the retained screenshot in the test report for the rendered planet and its three orbits. A callback alone cannot prove that pixels appeared.

For a device check, use your own signing settings and an authorized test iPhone. Check Metal presentation, touch, resume, reset and a second launch. An unsigned build only verifies compilation, packaging and linking.

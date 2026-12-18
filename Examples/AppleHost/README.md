# Signal

A small SwiftUI host for an interactive Godot 4.9 scene on iPhone. Tap the planet to change its color. The count lives entirely in [the scene](Scene/signal.gd). [SwiftUI](App/SignalApp.swift) shows the value received from Godot and sends a method call to reset it. Even the initial zero is a round trip through the engine.

## Verify locally

Complete the [Kit setup](../../README.md#start-here) through `make runtime`.
Run `./verify.sh` in this directory. The export checks GodotApple’s pinned
editor receipt first. The script creates and cleans up a disposable iPhone 18 Pro
simulator on iOS 27.3. It exports the scene from a clean directory,
regenerates the Xcode project with its reviewed lock, builds for testing,
runs XCTest and links an unsigned iPhone Release app.

Both builds check the resolved source packages, actual engine archive,
embedded revision, target SDK and bundled pack. Run
`../../scripts/build-root` to locate the AppleHost logs and test reports.
Keep the generated project and resource pack out of Git.

## What the tests prove

- A missing pack surfaces a startup failure.
- The first label proves that the scene was found, the native call ran and the signal reached SwiftUI.
- A tap increments the counter. The test waits for iOS to background the app and for Godot to report a drawn frame after regaining focus. Only then does it tap again and expect exactly two. The native reset returns it to zero.
- The [simulator probe](App/SurfaceProbe.swift) hosts the same Godot pack in a smaller SwiftUI frame. XCTest launches it at native resolution and at half width and height. For each run it checks the window's actual pixel dimensions against screenshot density, taps the center, drags between opposite corners and repeats the checks after resizing. Godot reports the press, drag and release positions. Canvas stretching is disabled for these measurements.
- The probe counts callbacks from a running display link with valid timestamps. The count must stop changing while paused and increase after resuming. The ordinary sample does not install a frame observer.
- Inspect the retained screenshot in the test report for the rendered planet and its three orbits. A callback alone cannot prove that pixels appeared.

For a device check, use your own signing settings and an authorized test iPhone. Check Metal presentation, touch, resume, reset and a second launch. An unsigned build only verifies compilation, packaging and linking.

# Axolotl SwiftUI sample

This iOS 27.3 example embeds the Godot project in a Swift 6 app. Follow
the [Kit setup](../../README.md#start-here) through `make runtime` first.

The container shows the score and a **Restart game** button above the Godot
view. The button calls `new_game()` on the Godot `Main` node. The game emits
`score_changed(value)` when the score resets or increases. SwiftUI connects to
this signal and updates its score label. See `App/AxolotlDemoApp.swift` and
`GodotProject/main.gd` for both sides of this exchange.

Run `make build-ios-simulator` here. The script checks the pinned editor,
imports a clean copy of the project, exports the pack and runs XcodeGen.
It verifies the package locks, linked engine and bundled pack in the
arm64 simulator build. To
regenerate only the pack and project use `make project`. The tracked
inputs are the Godot source, Swift source, project specification and lock.

See `GodotProject/LICENSE`, `GodotProject/THIRD_PARTY.md`, and
`GodotProject/fonts/LICENSE.txt` for the licenses and attributions.

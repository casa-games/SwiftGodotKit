# Axolotl SwiftUI sample

This iOS 27.2 example embeds the Godot project in a Swift 6 app. Follow
the [Kit setup](../../README.md#start-here) through `make doctor` first.

The container shows the score and a **Restart game** button above the Godot
view. The button calls `new_game()` on the Godot `Main` node. The game emits
`score_changed(value)` when the score resets or increases. SwiftUI connects to
this signal and updates its score label. See `App/AxolotlDemoApp.swift` and
`GodotProject/main.gd` for both sides of this exchange.

Run `make build-ios-simulator` here with `GODOT_BIN` set to the official
4.8 stable editor. This imports a clean copy of the project, exports the
pack, runs XcodeGen and verifies the locked arm64 simulator build. To
regenerate only the pack and project use `make project`. The tracked
inputs are the Godot source, Swift source, project specification and lock.

See `GodotProject/LICENSE`, `GodotProject/THIRD_PARTY.md`, and
`GodotProject/fonts/LICENSE.txt` for the licenses and attributions.

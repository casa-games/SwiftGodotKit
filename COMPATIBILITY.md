# Godot 4.8 on iOS

This development baseline covers a single embedded engine in an arm64 iPhone
app. Use these sibling revisions to reproduce the integration on Apple silicon.
The host and demo use Swift 6 language mode in both configurations.

| Component | Tested revision | Responsibility |
| --- | --- | --- |
| Godot Engine | `6b1d9928daae3867beddb1110a99468b4b09cf34` | Official 4.8 stable source and matching editor for pack export |
| GodotApple | `009667522956abd03c162dda7617cdc245387b49` | Apply the embedding patch and build the two iOS libraries |
| SwiftGodot | `669f8aa9f7679266d8a5cb89247b02e2f32ee36b` | Generate Swift 6 bindings for the 4.8 API |
| SwiftGodotKit | `2bf818e667d30c8436d6e07fcb09fcd7b02da946` | Host the engine and run the Signal example |

The Swift forks retain the original histories of
[SwiftGodot](https://github.com/migueldeicaza/SwiftGodot/commit/3a4b608044504c86edf1e9d54441cbcd0f883d49)
and [SwiftGodotKit](https://github.com/migueldeicaza/SwiftGodotKit/commit/b361ea0bc752dfe3dc596c8c6d906750631aba4f).
The bindings adapt selected ideas from
[Cafecito Games](https://github.com/cafecito-games/SwiftGodot/commit/c12e61bd58b7f15bd462ad7966ddd7a3e85de788).
GodotApple keeps a small patch and builds from a checksum-pinned engine archive.

## Verification

The local run used Xcode 27.2 (27B52), Swift 6.4.2, XcodeGen 2.49.1 and the
iOS 27.2 SDK and simulator. Source mode resolved SwiftSyntax 603.0.2 and
swift-argument-parser 1.8.2. For comparison the binary mode selected
SwiftGodotBinary 0.99.2. The two modes used separate builds of the same
[Signal example](Examples/AppleHost/README.md) with the same GodotApple libraries.

| Check | Result |
| --- | --- |
| Engine packaging and Kit staging | 10 packaging and 5 staging tests passed. Both slices matched the build receipt. |
| SwiftGodot | 126 Swift tests and 559 headless Godot tests passed in full runs. See the timing caveat below. |
| SwiftGodotKit | Six simulator tests passed with each binding provider. |
| Signal on the simulator | Both providers passed startup failure, touch, signal delivery, resume and reset. The source configuration passed the two UI tests twice in succession. |
| Signal for arm64 iPhone | Both Release products linked without build warnings. Each contained the expected engine revision and exported scene pack. Both were unsigned. |

Follow the [build instructions](README.md#start-here), then run the
[example checks](Examples/AppleHost/README.md#verify-locally) for each provider.
Build Release as well as Debug. Only the optimized library build exposed the
warning about writing a Godot bitfield directly into a Swift option set. The
generator now receives the 64-bit integer and constructs the option set from it.

## Limits

- The simulator uses OpenGL ES. The unsigned iPhone build targets Metal.
  Device presentation, input, backgrounding and a second launch need hardware.
- Two headless runs during concurrent builds missed a same-frame signal
  assertion after the engine executor reached its 5 ms wait limit. Another
  run after compilation logged a late arrival during cancellation and still
  passed all 559 tests. Code that depends on same-frame delivery needs a
  separate timing check under load.
- The headless test process reported 67 unclaimed StringNames at shutdown.
  Audit cached engine names before relying on repeated starts in one process.
  The generator also skips one editor-only typed dictionary callback.
  The SwiftGodot checkout documents these boundaries in `SWIFT6.md`.
- The package declares iOS 17 as its minimum. This run covers iOS 27.2 only.
  Review licensing, notices and the artifact checksum before distribution.

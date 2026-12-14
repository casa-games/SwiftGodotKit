# Godot 4.8 on iOS

This development baseline covers a single embedded engine in an arm64 iPhone
app. Use these sibling revisions to reproduce the integration on Apple silicon.
The host and demo use Swift 6 language mode in both configurations.

| Component | Tested revision | Responsibility |
| --- | --- | --- |
| Godot Engine | `6b1d9928daae3867beddb1110a99468b4b09cf34` | Official 4.8 stable source and matching editor for pack export |
| GodotApple | `a6529546c716fec3deb5d93d225e281bd79a7c69` | Apply the embedding patch and build the two iOS libraries |
| SwiftGodot | `e05280fc1a0404e6f85d468710f92c0a61d8df59` | Generate Swift 6 bindings for the 4.8 API |
| SwiftGodotKit | `a21c2723b6555250c8d68b453f8e19f749b3822c` | Host the engine and run the Signal example |

The Swift forks retain the original histories of
[SwiftGodot](https://github.com/migueldeicaza/SwiftGodot/commit/3a4b608044504c86edf1e9d54441cbcd0f883d49)
and [SwiftGodotKit](https://github.com/migueldeicaza/SwiftGodotKit/commit/b361ea0bc752dfe3dc596c8c6d906750631aba4f).
The bindings adapt selected ideas from
[Cafecito Games](https://github.com/cafecito-games/SwiftGodot/commit/c12e61bd58b7f15bd462ad7966ddd7a3e85de788).
GodotApple keeps a small patch and builds from a checksum-pinned engine archive.

## Verification

Xcode 27.2 (27B52), Swift 6.4.2, XcodeGen 2.49.1, the iOS 27.2 SDK and an
arm64 iPhone 18 Pro simulator were used for this run. The [Signal example](Examples/AppleHost/README.md)
uses the local source packages. SwiftGodotBinary 0.99.2 remains a comparison
provider for the host tests. It does not include this fork's binding fixes.

| Check | Result |
| --- | --- |
| GodotApple and staging | 13 packaging and 5 staging tests passed. Both engine archives and headers verified. |
| Native boundary | 216 guarded return-width measurements in 36 processes. The deliberately unbalanced control showed the expected growth. |
| SwiftGodot | 126 Swift tests and 560 engine tests passed. A verbose repeat reported no unclaimed names. |
| Ownership | Debug and Release with and without `with_multi_process` passed 140 checks, including 888 extension reload cycles. |
| Scheduling | 1,080 paired deliveries and 144 exact three-frame waits passed under idle, suspending and blocking worker conditions. |
| Editor | Six launches verified retained selections through the Swift override. Both generator layouts accounted for 48 intentional pointer exclusions. |
| SwiftGodotKit | 12 simulator tests passed with each provider, including recursive startup, stale handles, deferred stop and revoked listeners. |
| Signal on the simulator | Both UI tests passed four times each. Both also passed with AddressSanitizer enabled for the app build. |
| Signal for arm64 iPhone | The unsigned Release app linked without build warnings. The engine archive matched the device slice. |

Follow the [build instructions](README.md#start-here) and
[example checks](Examples/AppleHost/README.md#verify-locally). See `SWIFT6.md`
in the matching SwiftGodot checkout for the binding probes. Keep the optimized
iPhone build in the checks. The Swift 6.4.2 optimizer rejected an optional
actor identity comparison that compiled in Debug. The binding now unwraps
the caller before comparing identities.

## Limits

- The simulator uses OpenGL ES. The iPhone build targets Metal. Device
  presentation, input, backgrounding and relaunch still need hardware.
- The simulator run covers iOS 27.2. The package minimum is iOS 17. Frame
  waits use a scoped task executor from iOS 18 onward. The earlier fallback
  has a bounded wait and remains sensitive to worker availability.
- An immediate listener requires an engine-thread emitter. Awaiting a signal
  allows later-frame delivery. A transition to SwiftUI can add further delay.
- Extension reloads use an existing engine. This host supports a single engine
  lifetime. Destroying and recreating that engine in one process remains
  unverified. The special shared-runtime shutdown fixture deliberately leaves
  one cached default resource until process exit.
- AddressSanitizer covered the simulator app build. The prebuilt C++ engine
  archive was not instrumented. Review notices and checksums before distribution.

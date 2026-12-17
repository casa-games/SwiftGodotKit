import Foundation
import SwiftGodot

// Exercise class lookup before SceneTree exists and after scene teardown.
@Godot final class BridgeCoreMarker: Object {}

@_cdecl("swift_probe")
public func swift_probe(_ i: OpaquePointer?, _ l: OpaquePointer?, _ e: OpaquePointer?) -> UInt8 {
    guard let i, let l, let e else { return 0 }
    initializeSwiftModule(i, l, e, initHook: { level in
        MainActor.assumeIsolated {
            if level == .core {
                register(type: BridgeCoreMarker.self)
                precondition(ClassDB.classExists(class: "BridgeCoreMarker"))
                precondition(registeredUserType(named: "BridgeCoreMarker") === BridgeCoreMarker.self)
            }
            SwiftGodotHostBridge.initialize(at: level)
            if level == .scene {
                precondition(registeredUserType(named: "SwiftGodotHostBridge") === SwiftGodotHostBridge.self)
                precondition(ClassDB.classExists(class: "SwiftGodotHostBridge"))
                print("Audit: bridge registered in both registries")
            }
        }
    }, deInitHook: { level in
        MainActor.assumeIsolated {
            if level == .core {
                unregister(type: BridgeCoreMarker.self)
                precondition(!ClassDB.classExists(class: "BridgeCoreMarker"))
                precondition(registeredUserType(named: "BridgeCoreMarker") == nil)
                print("Audit: core registration removed")
            }
            SwiftGodotHostBridge.deinitialize(at: level)
            if level == .scene {
                SwiftGodotHostBridge.deinitialize(at: level)
                precondition(registeredUserType(named: "SwiftGodotHostBridge") == nil)
                precondition(!ClassDB.classExists(class: "SwiftGodotHostBridge"))
                print("Audit: duplicate bridge cleanup safe in both registries")
            }
        }
    }, minimumInitializationLevel: .core)
    return 1
}

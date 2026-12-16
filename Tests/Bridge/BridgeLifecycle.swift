import Foundation
import SwiftGodot
@_cdecl("swift_probe")
public func swift_probe(_ i: OpaquePointer?, _ l: OpaquePointer?, _ e: OpaquePointer?) -> UInt8 {
    guard let i, let l, let e else { return 0 }
    initializeSwiftModule(i, l, e, initHook: { level in
        MainActor.assumeIsolated {
            SwiftGodotHostBridge.initialize(at: level)
            if level == .scene {
                precondition(registeredUserType(named: "SwiftGodotHostBridge") === SwiftGodotHostBridge.self)
                precondition(ClassDB.classExists(class: "SwiftGodotHostBridge"))
                print("Audit: bridge registered in both registries")
            }
        }
    }, deInitHook: { level in
        MainActor.assumeIsolated {
            SwiftGodotHostBridge.deinitialize(at: level)
            if level == .scene {
                SwiftGodotHostBridge.deinitialize(at: level)
                precondition(registeredUserType(named: "SwiftGodotHostBridge") == nil)
                precondition(!ClassDB.classExists(class: "SwiftGodotHostBridge"))
                print("Audit: duplicate bridge cleanup safe in both registries")
            }
        }
    })
    return 1
}

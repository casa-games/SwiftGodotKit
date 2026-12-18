import Foundation
import SwiftGodot

// Exercise class lookup before SceneTree exists and after scene teardown.
@Godot final class BridgeCoreMarker: Object {}

// Keep the host alive while the scene removes and re-registers its bridge.
@Godot @MainActor
final class BridgeAudit: Node {
    @Callable
    func exchange(_ id: Int64, _ sequence: Int64) -> Bool {
        guard let bridge = GD.instanceFromId(instanceId: id) as? SwiftGodotHostBridge else {
            return false
        }
        var replies = 0
        var valid = false
        bridge.onMessageToHost = { message in
            replies += 1
            valid = Int64(message["reply"]) == sequence && BridgeRouting.routedViewId(from: message) == id
        }
        defer { bridge.onMessageToHost = nil }
        let payload = VariantDictionary()
        payload[BridgeRouting.viewIdKey] = Variant(id)
        payload["sequence"] = Variant(sequence)
        bridge.receiveMessageFromHost(message: payload)
        return replies == 1 && valid
    }

    @Callable
    func create() -> Node? {
        SwiftGodotHostBridge()
    }

    @Callable
    func reload() -> Bool {
        SwiftGodotHostBridge.deinitialize(at: .scene)
        guard !ClassDB.classExists(class: "SwiftGodotHostBridge"),
              registeredUserType(named: "SwiftGodotHostBridge") == nil else { return false }
        SwiftGodotHostBridge.initialize(at: .scene)
        // Reading again in the same registration must not redeclare members.
        _ = SwiftGodotHostBridge.classInitializer
        return ClassDB.classExists(class: "SwiftGodotHostBridge") &&
            registeredUserType(named: "SwiftGodotHostBridge") === SwiftGodotHostBridge.self
    }
}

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
                register(type: BridgeAudit.self)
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
                unregister(type: BridgeAudit.self)
                SwiftGodotHostBridge.deinitialize(at: level)
                precondition(registeredUserType(named: "SwiftGodotHostBridge") == nil)
                precondition(!ClassDB.classExists(class: "SwiftGodotHostBridge"))
                print("Audit: duplicate bridge cleanup safe in both registries")
            }
        }
    }, minimumInitializationLevel: .core)
    return 1
}

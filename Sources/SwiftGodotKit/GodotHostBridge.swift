import Foundation
import SwiftGodot
internal import GDExtension

@MainActor
final class SwiftGodotHostBridge: Node {
    static let nodeName = "__swiftgodotkit_bridge__"

    // This class is registered manually, outside the generated extension entry point.
    static func initialize(at level: ExtensionInitializationLevel) {
        if level == .scene { register(type: SwiftGodotHostBridge.self) }
    }

    static func deinitialize(at level: ExtensionInitializationLevel) {
        if level == .scene { unregister(type: SwiftGodotHostBridge.self) }
    }

    var onMessageToHost: ((VariantDictionary) -> Void)?
    private var lastHostViewId: Int64?

    public func emitMessageToHost(message: VariantDictionary) {
        let payload = VariantDictionary(from: message)
        if !payload.has(key: Variant(BridgeRouting.viewIdKey)), let lastHostViewId {
            payload[BridgeRouting.viewIdKey] = Variant(lastHostViewId)
        }
        onMessageToHost?(payload)
    }

    public func receiveMessageFromHost(message: VariantDictionary) {
        lastHostViewId = BridgeRouting.routedViewId(from: message)
        _ = emitSignal("messageFromHost", Variant(message))
    }

    override public class var classInitializer: Void {
        let _ = super.classInitializer
        MainActor.assumeIsolated { initializeClass() }
    }

    private static func initializeClass() {
        // Match @Godot. A class may register again in the same Swift process.
        guard swiftGodotShouldInitializeClass(type: SwiftGodotHostBridge.self) else { return }
        let classInfo = ClassInfo<SwiftGodotHostBridge>(name: "SwiftGodotHostBridge")
        let messageArgument = PropInfo(
            propertyType: .dictionary,
            propertyName: "message",
            className: "",
            hint: .none,
            hintStr: "",
            usage: .default
        )
        classInfo.registerSignal(name: "messageFromHost", arguments: [messageArgument])
        classInfo.registerMethod(
            name: "emitMessageToHost",
            flags: .default,
            returnValue: nil,
            arguments: [messageArgument],
            function: { bridge in
                { args in
                    MainActor.preconditionIsolated()
                    return bridge.emitMessageToHostFromGodot(args: args)
                }
            }
        )
    }

    private func emitMessageToHostFromGodot(args: borrowing Arguments) -> Variant? {
        guard let first = args.first,
              let value = first,
              let message = VariantDictionary(value)
        else {
            return nil
        }
        emitMessageToHost(message: message)
        return nil
    }
}

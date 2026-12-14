// Calls the engine classes that are specific to SwiftGodotKit. SwiftGodot's
// generated bindings only need the standard Godot 4.7 API.

#if os(macOS) || os(iOS)
import SwiftGodot
import SwiftGodotRuntime

@MainActor
enum AppleNativeSurfaceBridge {
    static func create(layer: UInt) -> RefCounted? {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.create) else { return nil }
        var result = GodotNativeObjectPointer(bitPattern: 0)
        withUnsafePointer(to: layer) { layerPtr in
            let args: [UnsafeRawPointer?] = [UnsafeRawPointer(layerPtr)]
            args.withUnsafeBufferPointer { buffer in
                calls.ptrcall(method, nil, buffer.baseAddress, &result)
            }
        }
        guard let result else { return nil }
        // The runtime class is a RefCounted subclass that SwiftGodot does not generate.
        return getOrInitSwiftObject(nativeHandle: result, ownership: .godotApiReturn)
    }

    static func bindWindow(layer: UInt, to window: SwiftGodot.Window) -> Bool {
        guard let surface = create(layer: layer) else { return false }
        guard let calls = SurfaceCalls.active, let method = calls.bind(.setWindowSurface) else { return false }
        withUnsafePointer(to: surface.handle) { surfacePtr in
            let args: [UnsafeRawPointer?] = [UnsafeRawPointer(surfacePtr)]
            args.withUnsafeBufferPointer { buffer in
                calls.ptrcall(method, window.handle, buffer.baseAddress, nil)
            }
        }
        return true
    }
}
#endif

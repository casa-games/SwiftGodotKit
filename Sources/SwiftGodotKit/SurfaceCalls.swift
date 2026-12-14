import libgodot
import SwiftGodot
import SwiftGodotRuntime
internal import GDExtension

/// The embedded-only surface API is absent from stock Godot bindings.
/// Resolve the C entry points during startup and cache method handles only
/// for the lifetime of this engine. All use is on the iOS engine actor.
@MainActor
final class SurfaceCalls {
    static var active: SurfaceCalls?

    enum Method: Hashable {
        case create, setWindowSurface, setNativeSurface, getSingleton, resizeWindow
        case touchPress, touchDrag, touchesCanceled

        var signature: (StaticString, StaticString, Int64) {
            switch self {
            case .create: ("RenderingNativeSurfaceApple", "create", 4233771684)
            case .setWindowSurface: ("Window", "set_native_surface", 2894024005)
            case .setNativeSurface: ("DisplayServerAppleEmbedded", "set_native_surface", 2894024005)
            case .getSingleton: ("DisplayServerAppleEmbedded", "get_singleton", 3060309051)
            case .resizeWindow: ("DisplayServerAppleEmbedded", "resize_window", 3200960707)
            case .touchPress: ("DisplayServerAppleEmbedded", "touch_press", 3390648327)
            case .touchDrag: ("DisplayServerAppleEmbedded", "touch_drag", 1449279906)
            case .touchesCanceled: ("DisplayServerAppleEmbedded", "touches_canceled", 2230941749)
            }
        }
    }

    private var handles: [Method: UnsafeRawPointer] = [:]
    private let lookup: GDExtensionInterfaceClassdbGetMethodBind
    let ptrcall: GDExtensionInterfaceObjectMethodBindPtrcall

    init?(load: LGDExtensionInterfaceGetProcAddress) {
        guard let lookup = load("classdb_get_method_bind"),
              let ptrcall = load("object_method_bind_ptrcall") else { return nil }
        self.lookup = unsafeBitCast(lookup, to: GDExtensionInterfaceClassdbGetMethodBind.self)
        self.ptrcall = unsafeBitCast(ptrcall, to: GDExtensionInterfaceObjectMethodBindPtrcall.self)
    }

    func bind(_ method: Method) -> UnsafeRawPointer? {
        if let handle = handles[method] { return handle }
        let (type, name, hash) = method.signature
        var className = FastStringName(type)
        var methodName = FastStringName(name)
        let handle = withUnsafePointer(to: &className.content) { classPtr in
            withUnsafePointer(to: &methodName.content) { methodPtr in
                lookup(classPtr, methodPtr, hash)
            }
        }
        handles[method] = handle
        return handle
    }
}

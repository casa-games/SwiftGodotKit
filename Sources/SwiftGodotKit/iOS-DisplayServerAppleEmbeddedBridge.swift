//
//  iOS-DisplayServerAppleEmbeddedBridge.swift
//

#if os(iOS)
import SwiftGodot
import SwiftGodotRuntime

@MainActor
enum DisplayServerAppleEmbeddedBridge {
    typealias Handle = GodotNativeObjectPointer

    @discardableResult
    static func setNativeSurface(_ nativeSurface: RefCounted?) -> Bool {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.setNativeSurface) else { return false }
        withUnsafePointer(to: nativeSurface?.handle) { pArg0 in
            let args: [UnsafeRawPointer?] = [UnsafeRawPointer(pArg0)]
            args.withUnsafeBufferPointer { pArgs in
                calls.ptrcall(method, nil, pArgs.baseAddress, nil)
            }
        }
        return true
    }

    static func getSingleton() -> Handle? {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.getSingleton) else { return nil }
        var result = GodotNativeObjectPointer(bitPattern: 0)
        calls.ptrcall(method, nil, nil, &result)
        return result
    }

    @discardableResult
    static func resizeWindow(_ displayServer: Handle?, size: Vector2i, id: Int32) -> Bool {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.resizeWindow), let displayServer else { return false }
        let id = Int64(id)
        withUnsafePointer(to: size) { pArg0 in
            withUnsafePointer(to: id) { pArg1 in
                let args: [UnsafeRawPointer?] = [UnsafeRawPointer(pArg0), UnsafeRawPointer(pArg1)]
                args.withUnsafeBufferPointer { pArgs in
                    calls.ptrcall(method, displayServer, pArgs.baseAddress, nil)
                }
            }
        }
        return true
    }

    @discardableResult
    static func touchPress(
        _ displayServer: Handle?,
        idx: Int32,
        x: Int32,
        y: Int32,
        pressed: Bool,
        doubleClick: Bool,
        window: Int32
    ) -> Bool {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.touchPress), let displayServer else { return false }
        let idx = Int64(idx)
        let x = Int64(x)
        let y = Int64(y)
        let window = Int64(window)
        withUnsafePointer(to: idx) { pArg0 in
            withUnsafePointer(to: x) { pArg1 in
                withUnsafePointer(to: y) { pArg2 in
                    withUnsafePointer(to: pressed) { pArg3 in
                        withUnsafePointer(to: doubleClick) { pArg4 in
                            withUnsafePointer(to: window) { pArg5 in
                                let args: [UnsafeRawPointer?] = [
                                    UnsafeRawPointer(pArg0),
                                    UnsafeRawPointer(pArg1),
                                    UnsafeRawPointer(pArg2),
                                    UnsafeRawPointer(pArg3),
                                    UnsafeRawPointer(pArg4),
                                    UnsafeRawPointer(pArg5),
                                ]
                                args.withUnsafeBufferPointer { pArgs in
                                    calls.ptrcall(method, displayServer, pArgs.baseAddress, nil)
                                }
                            }
                        }
                    }
                }
            }
        }
        return true
    }

    @discardableResult
    static func touchDrag(
        _ displayServer: Handle?,
        idx: Int32,
        prevX: Int32,
        prevY: Int32,
        x: Int32,
        y: Int32,
        pressure: Double,
        tilt: Vector2,
        window: Int32
    ) -> Bool {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.touchDrag), let displayServer else { return false }
        let idx = Int64(idx)
        let prevX = Int64(prevX)
        let prevY = Int64(prevY)
        let x = Int64(x)
        let y = Int64(y)
        let window = Int64(window)
        withUnsafePointer(to: idx) { pArg0 in
            withUnsafePointer(to: prevX) { pArg1 in
                withUnsafePointer(to: prevY) { pArg2 in
                    withUnsafePointer(to: x) { pArg3 in
                        withUnsafePointer(to: y) { pArg4 in
                            withUnsafePointer(to: pressure) { pArg5 in
                                withUnsafePointer(to: tilt) { pArg6 in
                                    withUnsafePointer(to: window) { pArg7 in
                                        let args: [UnsafeRawPointer?] = [
                                            UnsafeRawPointer(pArg0),
                                            UnsafeRawPointer(pArg1),
                                            UnsafeRawPointer(pArg2),
                                            UnsafeRawPointer(pArg3),
                                            UnsafeRawPointer(pArg4),
                                            UnsafeRawPointer(pArg5),
                                            UnsafeRawPointer(pArg6),
                                            UnsafeRawPointer(pArg7),
                                        ]
                                        args.withUnsafeBufferPointer { pArgs in
                                            calls.ptrcall(method, displayServer, pArgs.baseAddress, nil)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return true
    }

    @discardableResult
    static func touchesCanceled(_ displayServer: Handle?, idx: Int32, window: Int32) -> Bool {
        guard let calls = SurfaceCalls.active, let method = calls.bind(.touchesCanceled), let displayServer else { return false }
        let idx = Int64(idx)
        let window = Int64(window)
        withUnsafePointer(to: idx) { pArg0 in
            withUnsafePointer(to: window) { pArg1 in
                let args: [UnsafeRawPointer?] = [UnsafeRawPointer(pArg0), UnsafeRawPointer(pArg1)]
                args.withUnsafeBufferPointer { pArgs in
                    calls.ptrcall(method, displayServer, pArgs.baseAddress, nil)
                }
            }
        }
        return true
    }
}
#endif
